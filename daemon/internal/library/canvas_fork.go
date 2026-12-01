package library

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/url"
	"os"
	"path"
	"slices"
	"strings"
	"time"
)

type ForkRequest struct {
	SourceCanvasID string  `json:"source_canvas_id"`
	SourceCardID   string  `json:"source_card_id"`
	X              float64 `json:"x"`
	Y              float64 `json:"y"`
}
type ForkResult struct {
	CanvasID string      `json:"canvas_id"`
	Card     StudyObject `json:"card"`
	Revision int64       `json:"revision"`
}

func (l *Library) ForkCard(ctx context.Context, id string, q ForkRequest) (out ForkResult, err error) {
	if !validStudyID(q.SourceCardID) || !finite(q.X) || !finite(q.Y) {
		return out, ErrStudyInvalid
	}
	src, err := l.resolveCanvas(ctx, q.SourceCanvasID)
	if err != nil {
		return out, err
	}
	defer src.Root.Close()
	dst, err := l.resolveCanvas(ctx, id)
	if err != nil {
		return out, err
	}
	defer dst.Root.Close()

	doc, err := readStudy(dst.Root, dst.Dir+"/study-canvas.json")
	if err != nil {
		return out, err
	}
	target, err := readMemory(dst)
	if err != nil {
		return out, err
	}
	p, err := l.prepareFork(ctx, src, dst, doc, q, studyID())
	if err != nil {
		return out, err
	}
	defer dst.Root.RemoveAll(p.stage)
	// Asset copying can take seconds. Only serialize the short publication step.
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
	current, err := l.resolveCanvas(ctx, dst.CanonicalID)
	if err != nil {
		return out, err
	}
	defer current.Root.Close()
	if current.Dir != dst.Dir {
		return out, ErrStudyConflict
	}
	if err = recoverCanvasTransaction(current); err != nil {
		return out, err
	}
	latest, err := readStudy(current.Root, current.Dir+"/study-canvas.json")
	if err != nil {
		return out, err
	}
	if latest.BaseHash != doc.BaseHash {
		return out, ErrStudyConflict
	}
	currentMemory, err := readMemory(current)
	if err != nil {
		return out, err
	}
	if currentMemory.Revision != target.Revision {
		return out, ErrStudyConflict
	}

	if err = p.publish(current); err != nil {
		return out, err
	}
	defer func() {
		if err != nil && p.assets {
			current.Root.RemoveAll(p.folder)
		}
	}()
	dst.meta = current.meta
	p.addTo(&doc, "")
	// Publish the new memory before the document. Until the document appears its
	// new ID is unreachable. Old material and old cards remain readable at every step.
	var rollback func() error
	if m := p.memory; m != nil {
		rel := dst.Dir + "/study-memory.json"
		before, e := dst.Root.ReadFile(rel)
		if e != nil && !errors.Is(e, os.ErrNotExist) {
			return out, e
		}
		target.Cards[p.card.ID] = *m
		target.Revision++
		if err = writeMemory(dst, target); err != nil {
			return out, err
		}
		rollback = func() error {
			if before == nil {
				return dst.Root.Remove(rel)
			}
			return writeStudyBytes(dst.Root, rel, before)
		}
	}
	saved, err := l.saveStudy(ctx, dst, doc)
	if err != nil {
		if rollback != nil {
			err = errors.Join(err, rollback())
		}
		return out, err
	}
	return ForkResult{CanvasID: dst.CanonicalID, Card: p.card, Revision: saved.Revision}, nil
}

func readForkConversation(h CanvasHandle, id string, out *StudyConversation) error {
	if !validStudyID(id) {
		return ErrStudyInvalid
	}
	dir := h.Dir + "/study-conversations"
	if err := checkedStudyDir(h.Root, dir, false); err != nil {
		return err
	}
	rel := dir + "/" + id + ".json"
	info, err := h.Root.Lstat(rel)
	if err != nil {
		return err
	}
	if !info.Mode().IsRegular() || info.Size() > 4<<20 {
		return ErrStudyInvalid
	}
	f, err := h.Root.Open(rel)
	if err != nil {
		return err
	}
	defer f.Close()
	return json.NewDecoder(io.LimitReader(f, 4<<20)).Decode(out)
}

type preparedFork struct {
	card          StudyObject
	strokes       []StudyStroke
	memory        *CardMemory
	version       int
	folder, stage string
	assets        bool
}

func (l *Library) prepareFork(ctx context.Context, src, dst CanvasHandle, doc StudyDocument, q ForkRequest, targetID string) (out preparedFork, err error) {
	if src.CanonicalID == dst.CanonicalID {
		return out, ErrStudyInvalid
	}
	original, err := readStudy(src.Root, src.Dir+"/study-canvas.json")
	if err != nil {
		return out, err
	}
	var card StudyObject
	for _, c := range original.Objects {
		if c.ID == q.SourceCardID {
			card = c
			break
		}
	}
	if card.ID == "" {
		return out, os.ErrNotExist
	}
	if err = l.snapshotCardNote(ctx, src, &card); err != nil {
		return out, err
	}
	if len(doc.Objects)+len(doc.PluginObjects) >= 2000 {
		return out, ErrStudyLimit
	}
	layer := ""
	for _, ly := range doc.Layers {
		if ly.Visible && !ly.Locked {
			layer = ly.ID
			break
		}
	}
	if layer == "" {
		return out, ErrStudyInvalid
	}
	memory, err := readMemory(src)
	if err != nil {
		return out, err
	}
	card.ID = targetID
	card.Layer = layer
	dx, dy := q.X-card.X, q.Y-card.Y
	card.X = q.X
	card.Y = q.Y
	card.CommitID = ""
	card.Origin = &StudyOrigin{CanvasID: src.CanonicalID, CardID: q.SourceCardID, Revision: original.Revision, ForkedAt: time.Now().Unix()}
	folder := dst.Dir + "/study-assets/" + card.ID
	stage := "notebooks/.canvas-fork-" + studyID()
	defer func() {
		if err != nil {
			dst.Root.RemoveAll(stage)
		}
	}()
	copied := map[string]string{}
	if card.Type == "video" && card.Path == "" && card.OriginalPath != "" {
		// Resolve the recording without reopening a path obtained from display text.
		if err = l.validateCanvasProvenance(ctx, src, StudyDocument{Objects: []StudyObject{card}}); err != nil {
			return out, err
		}
		card.Path = card.OriginalPath
	}
	copyFile := func(rel string) (string, error) {
		if rel == "" {
			return "", nil
		}
		if c, ok := copied[rel]; ok {
			return c, nil
		}
		if !strings.HasPrefix(rel, src.Dir+"/study-assets/") && !(card.Type == "video" && rel == card.OriginalPath) {
			return "", ErrStudyInvalid
		}
		if path.Clean(rel) != rel || strings.Contains(rel, "\\") || checkedStudyDir(src.Root, path.Dir(rel), false) != nil {
			return "", ErrStudyInvalid
		}
		st, e := src.Root.Lstat(rel)
		if e != nil {
			return "", e
		}
		if !st.Mode().IsRegular() || st.Size() > StudyAssetLimit {
			return "", ErrStudyInvalid
		}
		if e = checkedStudyDir(dst.Root, stage, true); e != nil {
			return "", e
		}
		target := folder + "/" + path.Base(rel)
		for _, existing := range copied {
			if target == existing {
				target = folder + "/" + studyID() + path.Ext(rel)
				break
			}
		}
		from, e := src.Root.Open(rel)
		if e != nil {
			return "", e
		}
		defer from.Close()
		to, e := dst.Root.OpenFile(stage+"/"+path.Base(target), os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0600)
		if e != nil {
			return "", e
		}
		copied[rel] = target
		n, e := io.Copy(to, io.LimitReader(from, StudyAssetLimit+1))
		if e == nil {
			e = to.Sync()
		}
		e = errors.Join(e, to.Close())
		if n != st.Size() || n > StudyAssetLimit {
			return "", ErrStudyLimit
		}
		return target, e
	}
	card.Path, err = copyFile(card.Path)
	if err != nil {
		return out, err
	}
	card.Source, err = copyFile(card.Source)
	if err != nil {
		return out, err
	}
	switch card.Type {
	case "lecture":
		card.Type = "text"
		card.Generation = "lecture-reference"
		card.Text = fmt.Sprintf("[%s](coursive://lecture/%s)", strings.NewReplacer("[", "\\[", "]", "\\]").Replace(card.Title), url.PathEscape(src.LectureID))
	case "conversation":
		// A forked discussion is a snapshot. Its old agent is never resumed in the new workspace.
		var conversation StudyConversation
		e := readForkConversation(src, card.ConversationID, &conversation)
		if e != nil && !errors.Is(e, os.ErrNotExist) {
			return out, e
		}
		var text strings.Builder
		for _, turn := range conversation.Turns {
			fmt.Fprintf(&text, "%s\n\n%s\n\n", turn.Question, turn.Answer)
		}
		text.WriteString(conversation.Draft)
		card.Type = "text"
		card.Text = text.String()
		card.ConversationID = ""
		card.Generation = ""
	}
	card.PDFColumn = ""
	card.SourceLectureID = ""
	card.OriginalPath = ""
	card.Sources = nil
	if card.DocumentID != "" {
		card.DocumentID = card.ID
	}
	for _, stroke := range original.Strokes {
		if stroke.Anchor == q.SourceCardID {
			// Existing StudyStroke points already track the world-space card transform.
			// A fork preserves that transform and translates its attached ink by the same delta.
			stroke.Points = slices.Clone(stroke.Points)
			for i := range stroke.Points {
				stroke.Points[i][0] += dx
				stroke.Points[i][1] += dy
			}
			stroke.ID = studyID()
			stroke.Anchor = card.ID
			stroke.Layer = layer
			out.strokes = append(out.strokes, stroke)
		}
	}

	out.card = card
	out.version = original.Version
	out.folder = folder
	out.stage = stage
	out.assets = len(copied) > 0
	if m, ok := memory.Cards[q.SourceCardID]; ok {
		out.memory = &m
	}
	return out, nil
}

func (p preparedFork) publish(h CanvasHandle) error {
	if !p.assets {
		return nil
	}
	if err := checkedStudyDir(h.Root, h.Dir+"/study-assets", true); err != nil {
		return err
	}
	if _, err := h.Root.Lstat(p.folder); !errors.Is(err, os.ErrNotExist) {
		if err != nil {
			return err
		}
		return ErrStudyConflict
	}
	return h.Root.Rename(p.stage, p.folder)
}

func (p preparedFork) addTo(d *StudyDocument, commit string) {
	card := p.card
	card.CommitID = commit
	d.Objects = append(d.Objects, card)
	d.Strokes = append(d.Strokes, p.strokes...)
	d.Version = max(d.Version, p.version)
}

func (l *Library) forkDraftCard(ctx context.Context, h CanvasHandle, d *StudyDocument, mem *StudyMemory, op DraftOperation, commit string) (*StudyMemory, func(), error) {
	src, err := l.resolveCanvas(ctx, op.Fork.SourceCanvasID)
	if err != nil {
		return mem, nil, err
	}
	defer src.Root.Close()
	id := studyID()
	if op.Card != nil {
		id = op.Card.ID
	}
	if !notebookID.MatchString(id) && op.Card != nil {
		// Asset directories are addressed by safe, host-generated identifiers.
		// The proposal's logical ID is used for connections, separately from its folder.
		if !validStudyID(id) || id == "." || id == ".." {
			return mem, nil, ErrStudyInvalid
		}
	}
	if cardIndex(*d, id) >= 0 {
		return mem, nil, ErrStudyConflict
	}
	p, err := l.prepareFork(ctx, src, h, *d, *op.Fork, studyID())
	if err != nil {
		return mem, nil, err
	}
	defer h.Root.RemoveAll(p.stage)
	p.card.ID = id
	for i := range p.strokes {
		p.strokes[i].Anchor = id
	}
	if p.memory != nil && mem == nil {
		m, err := readMemory(h)
		if err != nil {
			return nil, nil, err
		}
		m.Revision++
		mem = &m
	}
	if err = p.publish(h); err != nil {
		return mem, nil, err
	}
	p.addTo(d, commit)
	if p.memory != nil {
		mem.Cards[id] = *p.memory
	}
	return mem, func() {
		if p.assets {
			h.Root.RemoveAll(p.folder)
		}
	}, nil
}
