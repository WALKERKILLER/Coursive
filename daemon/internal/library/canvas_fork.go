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

	doc, err := dst.document()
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
	current, err := l.openCanvasLocked(ctx, dst.CanonicalID)
	if err != nil {
		return out, err
	}
	defer current.Root.Close()
	if current.Dir != dst.Dir {
		return out, ErrStudyConflict
	}
	latest, err := current.document()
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
	if m := p.Memory; m != nil {
		rel := dst.Dir + "/study-memory.json"
		before, e := dst.Root.ReadFile(rel)
		if e != nil && !errors.Is(e, os.ErrNotExist) {
			return out, e
		}
		target.Cards[p.Card.ID] = *m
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
	return ForkResult{CanvasID: dst.CanonicalID, Card: p.Card, Revision: saved.Revision}, nil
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

type forkSnapshot struct {
	Origin  StudyOrigin   `json:"origin"`
	Card    StudyObject   `json:"card"`
	Memory  *CardMemory   `json:"memory,omitempty"`
	Strokes []StudyStroke `json:"strokes,omitempty"`
	Version int           `json:"version"`
}

// Read exactly the source card, its discussion or linked note, memory and attached ink.
func (l *Library) readForkSnapshot(ctx context.Context, h CanvasHandle, id string) (snap forkSnapshot, err error) {
	doc, err := h.document()
	if err != nil {
		return snap, err
	}
	index := cardIndex(doc, id)
	if index < 0 {
		return snap, os.ErrNotExist
	}
	card := doc.Objects[index]
	if err := l.snapshotCardNote(ctx, h, &card); err != nil {
		return snap, err
	}
	if card.Type == "aside" {
		var conversation StudyConversation
		if err := readForkConversation(h, card.ConversationID, &conversation); err != nil && !errors.Is(err, os.ErrNotExist) {
			return snap, err
		}
		var text strings.Builder
		for _, turn := range conversation.Turns {
			fmt.Fprintf(&text, "%s\n\n%s\n\n", turn.Question, turn.Answer)
		}
		text.WriteString(conversation.Draft)
		card.Type, card.Text = "markdown", text.String()
		card.Generation, card.ConversationID = "", ""
	}
	m, err := readMemory(h)
	if err != nil {
		return snap, err
	}
	snap.Origin = StudyOrigin{CanvasID: h.CanonicalID, CardID: id, Revision: doc.Revision}
	snap.Card, snap.Version = card, doc.Version
	if entry, ok := m.Cards[id]; ok {
		snap.Memory = &entry
	}
	for _, stroke := range doc.Strokes {
		if stroke.Anchor == id {
			snap.Strokes = append(snap.Strokes, stroke)
		}
	}
	return snap, nil
}

// Ink already follows the source card's world-space rotation. Placement only
// translates the points and assigns the receiving card, document and layer.
func (s *forkSnapshot) place(d StudyDocument, q ForkRequest, id string) error {
	if !validStudyID(id) || id == "." || id == ".." || s.Version != studyDocumentVersion {
		return ErrStudyInvalid
	}
	if len(d.Objects)+len(d.PluginObjects) >= 2000 {
		return ErrStudyLimit
	}
	layer := ""
	for _, candidate := range d.Layers {
		if candidate.Visible && !candidate.Locked {
			layer = candidate.ID
			break
		}
	}
	if layer == "" {
		return ErrStudyInvalid
	}
	c := &s.Card
	dx, dy := q.X-c.X, q.Y-c.Y
	c.ID, c.Layer, c.X, c.Y = id, layer, q.X, q.Y
	s.Origin.ForkedAt = time.Now().Unix()
	c.Origin = &s.Origin
	c.CommitID = ""
	if c.DocumentID != "" {
		c.DocumentID = id
	}
	for i := range s.Strokes {
		stroke := &s.Strokes[i]
		stroke.ID, stroke.Layer, stroke.Anchor = studyID(), layer, id
		for j := range stroke.Points {
			stroke.Points[j][0] += dx
			stroke.Points[j][1] += dy
		}
	}
	return nil
}

func (s forkSnapshot) addDraftMemory(h CanvasHandle, mem *StudyMemory) (*StudyMemory, error) {
	if s.Memory == nil {
		return mem, nil
	}
	if mem == nil {
		m, err := readMemory(h)
		if err != nil {
			return nil, err
		}
		m.Revision++
		mem = &m
	}
	mem.Cards[s.Card.ID] = *s.Memory
	return mem, nil
}

type preparedFork struct {
	forkSnapshot
	folder, stage string
	assets        bool
}

func (l *Library) prepareFork(ctx context.Context, src, dst CanvasHandle, doc StudyDocument, q ForkRequest, targetID string) (out preparedFork, err error) {
	if src.CanonicalID == dst.CanonicalID {
		return out, ErrStudyInvalid
	}
	out.forkSnapshot, err = l.readForkSnapshot(ctx, src, q.SourceCardID)
	if err != nil {
		return out, err
	}
	if err = out.place(doc, q, targetID); err != nil {
		return out, err
	}
	card := &out.Card
	// Asset paths have their own host-generated ID. Drafts can name their cards.
	folder := dst.Dir + "/study-assets/" + studyID()
	stage := "notebooks/.canvas-fork-" + studyID()
	defer func() {
		if err != nil {
			dst.Root.RemoveAll(stage)
		}
	}()
	copied := map[string]string{}
	if card.Type == "video" && card.Path == "" && card.OriginalPath != "" {
		// Resolve the recording without reopening a path obtained from display text.
		if err = l.validateCanvasProvenance(ctx, src, StudyDocument{Objects: []StudyObject{*card}}); err != nil {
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
	if card.courseStream() {
		card.Type = "markdown"
		card.Generation = "lecture-reference"
		card.Text = fmt.Sprintf("[%s](coursive://lecture/%s)", strings.NewReplacer("[", "\\[", "]", "\\]").Replace(card.Title), url.PathEscape(card.SourceLectureID))
	}
	card.PDFColumn = ""
	card.SourceLectureID = ""
	card.OriginalPath = ""
	card.Sources = nil
	out.folder = folder
	out.stage = stage
	out.assets = len(copied) > 0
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

func (p forkSnapshot) addTo(d *StudyDocument, commit string) {
	card := p.Card
	card.CommitID = commit
	d.Objects = append(d.Objects, card)
	d.Strokes = append(d.Strokes, p.Strokes...)
}

func (l *Library) forkDraftCard(ctx context.Context, h CanvasHandle, d *StudyDocument, mem *StudyMemory, op DraftOperation, commit string) (*StudyMemory, func(), error) {
	src, err := l.openCanvasLocked(ctx, op.Fork.SourceCanvasID)
	if err != nil {
		return mem, nil, err
	}
	defer src.Root.Close()
	id := studyID()
	if op.Card != nil {
		id = op.Card.ID
	}
	if cardIndex(*d, id) >= 0 {
		return mem, nil, ErrStudyConflict
	}
	p, err := l.prepareFork(ctx, src, h, *d, *op.Fork, id)
	if err != nil {
		return mem, nil, err
	}
	defer h.Root.RemoveAll(p.stage)
	mem, err = p.addDraftMemory(h, mem)
	if err != nil {
		return nil, nil, err
	}
	if err = p.publish(h); err != nil {
		return mem, nil, err
	}
	p.addTo(d, commit)
	return mem, func() {
		if p.assets {
			h.Root.RemoveAll(p.folder)
		}
	}, nil
}
