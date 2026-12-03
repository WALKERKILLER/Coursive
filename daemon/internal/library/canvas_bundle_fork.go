package library

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"path"
	"strings"
	"time"
)

// A pending fork in a shared package must be reviewable without the sender's
// other canvas. The payload and its assets stay inert until the op is accepted.
type bundledFork struct {
	Origin  StudyOrigin   `json:"origin"`
	Card    StudyObject   `json:"card"`
	Memory  *CardMemory   `json:"memory,omitempty"`
	Strokes []StudyStroke `json:"strokes,omitempty"`
	Version int           `json:"version"`
}

func (l *Library) captureBundleFork(ctx context.Context, out *bundleSnapshot, op *DraftOperation, withMedia bool) error {
	h, err := l.resolveCanvas(ctx, op.Fork.SourceCanvasID)
	if err != nil {
		return err
	}
	defer h.Root.Close()
	d, err := h.document()
	if err != nil {
		return err
	}
	index := cardIndex(d, op.Fork.SourceCardID)
	if index < 0 {
		return os.ErrNotExist
	}
	c := d.Objects[index]
	if err := l.snapshotCardNote(ctx, h, &c); err != nil {
		return err
	}
	m, err := readMemory(h)
	if err != nil {
		return err
	}
	snap := bundledFork{Origin: StudyOrigin{CanvasID: h.CanonicalID, CardID: c.ID, Revision: d.Revision}, Version: d.Version}
	if entry, ok := m.Cards[c.ID]; ok {
		snap.Memory = &entry
	}
	for _, s := range d.Strokes {
		if s.Anchor == c.ID {
			snap.Strokes = append(snap.Strokes, s)
		}
	}
	folder := "assets/fork-snapshots/" + studyID()
	if c.Type == "video" && (!withMedia || c.Path == "" && c.OriginalPath == "") {
		c.Type = "markdown"
		c.Generation = "offline-video"
		c.Path = ""
		c.Source = ""
		if c.Text == "" {
			c.Text = c.Title
		}
	}
	if c.Type == "aside" {
		var conv StudyConversation
		if err := readForkConversation(h, c.ConversationID, &conv); err != nil && !os.IsNotExist(err) {
			return err
		}
		var text strings.Builder
		for _, turn := range conv.Turns {
			fmt.Fprintf(&text, "%s\n\n%s\n\n", turn.Question, turn.Answer)
		}
		text.WriteString(conv.Draft)
		c.Text = text.String()
		c.Type = "markdown"
		c.ConversationID = ""
	}
	if c.Type == "video" && c.Path == "" {
		if err := l.validateCanvasProvenance(ctx, h, StudyDocument{Objects: []StudyObject{c}}); err != nil {
			return err
		}
		c.Path = c.OriginalPath
	}
	for _, field := range []*string{&c.Path, &c.Source} {
		rel := *field
		if rel == "" {
			continue
		}
		if !strings.HasPrefix(rel, h.Dir+"/study-assets/") && !(rel == c.OriginalPath && c.Type == "video") {
			return ErrStudyInvalid
		}
		target := folder + "/" + studyHash(rel)[:16] + path.Ext(rel)
		if c.Type == "pdf" {
			// The page renderer opens source.pdf beside its page previews.
			target = folder + "/" + path.Base(rel)
		}
		out.files[target] = rel
		*field = target
	}
	c.OriginalPath = ""
	c.SourceLectureID = ""
	c.PDFColumn = ""
	c.Origin = nil
	c.CommitID = ""
	c.Sources = nil
	snap.Card = c
	raw, err := json.Marshal(snap)
	if err != nil {
		return err
	}
	op.ForkSnapshot = folder + "/snapshot.json"
	out.json[op.ForkSnapshot] = raw
	return nil
}
func adoptBundledFork(h CanvasHandle, d *StudyDocument, mem *StudyMemory, op DraftOperation, commit string) (*StudyMemory, error) {
	rel := op.ForkSnapshot
	if !strings.HasPrefix(rel, h.Dir+"/study-assets/fork-snapshots/") || path.Base(rel) != "snapshot.json" || checkedStudyDir(h.Root, path.Dir(rel), false) != nil {
		return mem, ErrStudyInvalid
	}
	var snap bundledFork
	if err := readCommitJSON(h, rel, &snap); err != nil {
		return mem, err
	}
	if snap.Origin.CanvasID != op.Fork.SourceCanvasID || snap.Origin.CardID != op.Fork.SourceCardID || op.Card == nil || cardIndex(*d, op.Card.ID) >= 0 {
		return mem, ErrStudyInvalid
	}
	c := snap.Card
	dx, dy := op.Fork.X-c.X, op.Fork.Y-c.Y
	c.X = op.Fork.X
	c.Y = op.Fork.Y
	c.ID = op.Card.ID
	c.Origin = &snap.Origin
	c.Origin.ForkedAt = time.Now().Unix()
	c.CommitID = commit
	c.Layer = ""
	for _, layer := range d.Layers {
		if layer.Visible && !layer.Locked {
			c.Layer = layer.ID
			break
		}
	}
	if c.Layer == "" {
		return mem, ErrStudyInvalid
	}
	if c.DocumentID != "" {
		c.DocumentID = c.ID
	}
	d.Objects = append(d.Objects, c)
	d.Version = max(d.Version, snap.Version)
	for _, stroke := range snap.Strokes {
		stroke.ID = studyID()
		stroke.Anchor = c.ID
		stroke.Layer = c.Layer
		for i := range stroke.Points {
			stroke.Points[i][0] += dx
			stroke.Points[i][1] += dy
		}
		d.Strokes = append(d.Strokes, stroke)
	}
	if snap.Memory != nil {
		if mem == nil {
			m, err := readMemory(h)
			if err != nil {
				return nil, err
			}
			m.Revision++
			mem = &m
		}
		mem.Cards[c.ID] = *snap.Memory
	}
	return mem, nil
}
