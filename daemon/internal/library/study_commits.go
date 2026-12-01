package library

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"os"
	"path"
	"reflect"
	"slices"
	"sort"
	"time"
)

type CardChange struct {
	Before StudyObject `json:"before"`
	After  StudyObject `json:"after"`
}
type CanvasCommit struct {
	ID          string       `json:"commit_id"`
	CanvasID    string       `json:"canvas_id"`
	DraftID     string       `json:"draft_id"`
	Title       string       `json:"title"`
	Author      DraftAuthor  `json:"author"`
	CreatedAt   int64        `json:"created_at"`
	Reverted    bool         `json:"reverted"`
	CardChanges []CardChange `json:"card_changes,omitempty"`
	Connections []string     `json:"connections,omitempty"`
}
type DraftResult struct {
	Draft    *CanvasDraft  `json:"draft,omitempty"`
	Commit   *CanvasCommit `json:"commit,omitempty"`
	Revision int64         `json:"revision"`
}
type canvasTransaction struct {
	Before string       `json:"before"`
	After  string       `json:"after"`
	Commit CanvasCommit `json:"commit"`
	Draft  *CanvasDraft `json:"draft,omitempty"`
	Memory *StudyMemory `json:"memory,omitempty"`
}

const canvasWAL = "study-transaction.local.json"

func readCommitJSON(h CanvasHandle, rel string, v any) error {
	st, err := h.Root.Lstat(rel)
	if err != nil {
		return err
	}
	if !st.Mode().IsRegular() || st.Size() > StudyDocumentLimit {
		return ErrStudyInvalid
	}
	f, err := h.Root.Open(rel)
	if err != nil {
		return err
	}
	defer f.Close()
	b, err := io.ReadAll(io.LimitReader(f, StudyDocumentLimit+1))
	if err != nil {
		return err
	}
	if len(b) > StudyDocumentLimit {
		return ErrStudyLimit
	}
	return json.Unmarshal(b, v)
}

func readCommit(h CanvasHandle, id string) (CanvasCommit, error) {
	var c CanvasCommit
	if !notebookID.MatchString(id) {
		return c, ErrStudyInvalid
	}
	dir := h.Dir + "/study-commits"
	if err := checkedStudyDir(h.Root, dir, false); err != nil {
		return c, err
	}
	if err := readCommitJSON(h, dir+"/"+id+".json", &c); err != nil {
		return c, err
	}
	if c.CanvasID != h.CanonicalID || c.ID != id {
		return c, ErrStudyInvalid
	}
	return c, nil
}

// The atomic document rename is the decision point. A restart can finish all
// sidecars from the journal, or discard it when the original document remains.
func recoverCanvasTransaction(h CanvasHandle) error {
	var tx canvasTransaction
	rel := h.Dir + "/" + canvasWAL
	if err := readCommitJSON(h, rel, &tx); err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return nil
		}
		return err
	}
	if tx.Commit.CanvasID != h.CanonicalID || !notebookID.MatchString(tx.Commit.ID) {
		return ErrStudyInvalid
	}
	doc, err := readStudy(h.Root, h.Dir+"/study-canvas.json")
	if err != nil {
		return err
	}
	switch doc.BaseHash {
	case tx.Before:
		return h.Root.Remove(rel)
	case tx.After:
		dir := h.Dir + "/study-commits"
		if err := checkedStudyDir(h.Root, dir, true); err != nil {
			return err
		}
		data, err := json.Marshal(tx.Commit)
		if err != nil {
			return err
		}
		if err = writeStudyBytes(h.Root, dir+"/"+tx.Commit.ID+".json", data); err != nil {
			return err
		}
		if tx.Draft != nil {
			if !notebookID.MatchString(tx.Draft.ID) || tx.Draft.CanvasID != h.CanonicalID {
				return ErrStudyInvalid
			}
			if err = writeDraft(h, *tx.Draft); err != nil {
				return err
			}
		}
		if tx.Memory != nil {
			if err = validateMemory(*tx.Memory, doc, h.CanonicalID); err != nil {
				return err
			}
			if err = writeMemory(h, *tx.Memory); err != nil {
				return err
			}
		}
		return h.Root.Remove(rel)
	default:
		return ErrStudyConflict
	}
}

func (l *Library) publishCanvasTransaction(ctx context.Context, h CanvasHandle, d StudyDocument, tx canvasTransaction) (int64, error) {
	if err := l.validateCanvasProvenance(ctx, h, d); err != nil {
		return 0, err
	}
	if err := validateStudy(d, h.Root, h.Dir, h.Kind == "notebook"); err != nil {
		return 0, err
	}
	if tx.Draft != nil {
		b, err := json.Marshal(tx.Draft)
		if err != nil {
			return 0, err
		}
		if len(b) > 128<<10 {
			return 0, ErrStudyLimit
		}
	}
	if tx.Memory != nil {
		if err := validateMemory(*tx.Memory, d, h.CanonicalID); err != nil {
			return 0, err
		}
	}
	after := d
	after.Revision++
	after.BaseHash = ""
	bytes, err := storedStudyBytes(after)
	if err != nil {
		return 0, err
	}
	tx.Before = d.BaseHash
	tx.After = studyHash(string(bytes))
	data, err := json.Marshal(tx)
	if err != nil {
		return 0, err
	}
	if len(data) > StudyDocumentLimit {
		return 0, ErrStudyLimit
	}
	if err = writeStudyBytes(h.Root, h.Dir+"/"+canvasWAL, data); err != nil {
		return 0, err
	}
	saved, saveErr := l.saveStudy(ctx, h, d)
	err = recoverCanvasTransaction(h)
	if saveErr != nil || err != nil {
		return 0, errors.Join(saveErr, err)
	}
	if tx.Memory != nil {
		l.refreshCanvasIndex(ctx, h, &saved)
	}
	return saved.Revision, nil
}

func (l *Library) ListCommits(ctx context.Context, id string) ([]CanvasCommit, error) {
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
	h, err := l.resolveCanvas(ctx, id)
	if err != nil {
		return nil, err
	}
	defer h.Root.Close()
	if err = recoverCanvasTransaction(h); err != nil {
		return nil, err
	}
	result := []CanvasCommit{}
	dir := h.Dir + "/study-commits"
	if err = checkedStudyDir(h.Root, dir, false); errors.Is(err, os.ErrNotExist) {
		return result, nil
	} else if err != nil {
		return nil, err
	}
	f, err := h.Root.Open(dir)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	names, err := f.ReadDir(-1)
	if err != nil {
		return nil, err
	}
	for _, entry := range names {
		name := entry.Name()
		if path.Ext(name) != ".json" {
			continue
		}
		c, err := readCommit(h, name[:len(name)-5])
		if err != nil {
			return nil, err
		}
		c.CardChanges = nil
		c.Connections = nil
		result = append(result, c)
	}
	sort.Slice(result, func(i, j int) bool { return result[i].CreatedAt > result[j].CreatedAt })
	return result, nil
}

// Anchored points are stored in world space by StudyCardTransform; translation
// of a live card translates its attached ink, detaching a card does not.
func translateCardInk(d *StudyDocument, id string, dx, dy float64) {
	if dx == 0 && dy == 0 {
		return
	}
	for i := range d.Strokes {
		if d.Strokes[i].Anchor == id {
			for j := range d.Strokes[i].Points {
				p := &d.Strokes[i].Points[j]
				p[0] += dx
				p[1] += dy
			}
		}
	}
}
func cardIndex(d StudyDocument, id string) int {
	return slices.IndexFunc(d.Objects, func(c StudyObject) bool { return c.ID == id })
}

func (l *Library) ApplyDraft(ctx context.Context, canvas, id string, ids []string) (DraftResult, error) {
	var result DraftResult
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
	h, err := l.resolveCanvas(ctx, canvas)
	if err != nil {
		return result, err
	}
	defer h.Root.Close()
	if err = recoverCanvasTransaction(h); err != nil {
		return result, err
	}
	draft, err := readDraft(h, id)
	if err != nil {
		return result, err
	}
	selected, err := selectDraftOperations(draft, ids)
	if err != nil {
		return result, err
	}
	d, err := readStudy(h.Root, h.Dir+"/study-canvas.json")
	if err != nil {
		return result, err
	}
	c := CanvasCommit{ID: studyID(), CanvasID: h.CanonicalID, DraftID: id, Title: draft.Title, Author: draft.Author, CreatedAt: time.Now().Unix()}
	result.Revision = d.Revision
	result.Draft = &draft
	accepted := 0
	var memory *StudyMemory
	cleanups := []func(){}
	installed := false
	defer func() {
		if !installed {
			for _, clean := range cleanups {
				clean()
			}
		}
	}()
	for i := range draft.Operations {
		op := &draft.Operations[i]
		if !selected[op.ID] || op.Status != "pending" || op.Kind == "connect" {
			continue
		}
		switch op.Kind {
		case "add", "add_widget":
			card := *op.Card
			if cardIndex(d, card.ID) >= 0 {
				return result, ErrStudyConflict
			}
			card.CommitID = c.ID
			if card.Layer == "" {
				card.Layer = d.Layers[0].ID
			}
			if card.Type == "widget" {
				d.Version = max(d.Version, studyWidgetFormat)
			}
			d.Objects = append(d.Objects, card)
		case "fork_card":
			if op.ForkSnapshot != "" {
				memory, err = adoptBundledFork(h, &d, memory, *op, c.ID)
				if err != nil {
					return result, err
				}
				break
			}
			m, clean, err := l.forkDraftCard(ctx, h, &d, memory, *op, c.ID)
			if clean != nil {
				cleanups = append(cleanups, clean)
			}
			if err != nil {
				return result, err
			}
			memory = m
		case "update", "move":
			index := cardIndex(d, op.Card.ID)
			if index < 0 {
				return result, ErrStudyConflict
			}
			before := d.Objects[index]
			if before.PositionLocked && op.Kind == "move" {
				return result, ErrStudyConflict
			}
			// Rival changes to the same field require a fresh proposal. Unrelated
			// handwriting or additions since proposal creation are always preserved.
			if op.Before == nil {
				return result, ErrStudyConflict
			}
			after := before
			if op.Kind == "move" {
				if before.X != op.Before.X || before.Y != op.Before.Y {
					return result, ErrStudyConflict
				}
				after.X = op.Card.X
				after.Y = op.Card.Y
				translateCardInk(&d, before.ID, after.X-before.X, after.Y-before.Y)
			} else {
				if before.Text != op.Before.Text || before.Title != op.Before.Title {
					return result, ErrStudyConflict
				}
				after.Title = op.Card.Title
				after.Text = op.Card.Text
			}
			d.Objects[index] = after
			c.CardChanges = append(c.CardChanges, CardChange{Before: before, After: after})
		default:
			return result, ErrStudyInvalid
		}
		op.Status = "accepted"
		op.CommitID = c.ID
		accepted++
	}
	for i := range draft.Operations {
		op := &draft.Operations[i]
		if !selected[op.ID] || op.Status != "pending" || op.Kind != "connect" {
			continue
		}
		e := *op.Connection
		if cardIndex(d, e.From) < 0 || cardIndex(d, e.To) < 0 {
			continue
		}
		e.CommitID = c.ID
		d.Connections = append(d.Connections, e)
		c.Connections = append(c.Connections, e.ID)
		op.Status = "accepted"
		op.CommitID = c.ID
		accepted++
	}
	if accepted == 0 {
		for _, op := range draft.Operations {
			if selected[op.ID] && op.CommitID != "" {
				prev, err := readCommit(h, op.CommitID)
				if err != nil {
					return result, err
				}
				result.Commit = &prev
				break
			}
		}
		return result, nil
	}
	draft.updateStatus()
	result.Revision, err = l.publishCanvasTransaction(ctx, h, d, canvasTransaction{Draft: &draft, Commit: c, Memory: memory})
	// A committed document may still need sidecar recovery on an I/O failure.
	if err != nil {
		if current, e := readStudy(h.Root, h.Dir+"/study-canvas.json"); e != nil || current.Revision != d.Revision {
			installed = true
		}
		return result, err
	}
	installed = true
	result.Commit = &c
	return result, nil
}

func (l *Library) RevertCommit(ctx context.Context, canvas, id string) (DraftResult, error) {
	var result DraftResult
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
	h, err := l.resolveCanvas(ctx, canvas)
	if err != nil {
		return result, err
	}
	defer h.Root.Close()
	if err = recoverCanvasTransaction(h); err != nil {
		return result, err
	}
	c, err := readCommit(h, id)
	if err != nil {
		return result, err
	}
	d, err := readStudy(h.Root, h.Dir+"/study-canvas.json")
	if err != nil {
		return result, err
	}
	result.Revision = d.Revision
	result.Commit = &c
	if c.Reverted {
		return result, nil
	}
	removed := map[string]bool{}
	for _, card := range d.Objects {
		if card.CommitID == id {
			removed[card.ID] = true
		}
	}
	for i := range d.Strokes {
		if removed[d.Strokes[i].Anchor] {
			d.Strokes[i].Anchor = ""
			d.Strokes[i].Page = 0
		}
	}
	d.Objects = slices.DeleteFunc(d.Objects, func(c StudyObject) bool { return removed[c.ID] })
	d.Connections = slices.DeleteFunc(d.Connections, func(e StudyConnection) bool { return e.CommitID == id || removed[e.From] || removed[e.To] })
	for i := len(c.CardChanges) - 1; i >= 0; i-- {
		delta := c.CardChanges[i]
		index := cardIndex(d, delta.After.ID)
		if index < 0 {
			continue
		}
		current := &d.Objects[index]
		// Only reverse fields still matching the accepted change. Preserve newer human edits.
		if delta.Before.Title != delta.After.Title && current.Title == delta.After.Title {
			current.Title = delta.Before.Title
		}
		if delta.Before.Text != delta.After.Text && current.Text == delta.After.Text {
			current.Text = delta.Before.Text
		}
		if (delta.Before.X != delta.After.X || delta.Before.Y != delta.After.Y) && current.X == delta.After.X && current.Y == delta.After.Y && !slices.ContainsFunc(d.Strokes, func(s StudyStroke) bool { return s.Anchor == current.ID }) {
			// With attached human ink the current position is part of the saved annotation.
			current.X = delta.Before.X
			current.Y = delta.Before.Y
		}
	}
	var mem *StudyMemory
	if len(removed) > 0 {
		m, err := readMemory(h)
		if err != nil {
			return result, err
		}
		before, err := json.Marshal(m)
		if err != nil {
			return result, err
		}
		projectMemory(&m, d)
		after, err := json.Marshal(m)
		if err != nil {
			return result, err
		}
		if !reflect.DeepEqual(before, after) {
			m.Revision++
			mem = &m
		}
	}
	c.Reverted = true
	result.Revision, err = l.publishCanvasTransaction(ctx, h, d, canvasTransaction{Commit: c, Memory: mem})
	return result, err
}
