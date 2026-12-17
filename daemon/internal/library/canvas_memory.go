package library

import (
	"context"
	"os"
	"reflect"
	"slices"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/canvas"
	"github.com/walkerkiller/coursive/daemon/internal/pluginfabric"
)

// CanvasMemory returns a canvas's card notes and clusters.
func (l *Library) CanvasMemory(ctx context.Context, id string) (CanvasMemory, error) {
	defer l.entities.Acquire(l.boardKey(id))()
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return CanvasMemory{}, err
	}
	defer root.Close()
	ref, err := l.canvasRefLocked(ctx, root, id)
	if err != nil {
		return CanvasMemory{}, err
	}
	d, err := canvas.ReadStudy(root, ref.dir)
	if err != nil {
		return CanvasMemory{}, err
	}
	m, err := canvas.ReadCanvasMemory(root, ref.dir)
	if err != nil {
		return m, err
	}
	canvas.ProjectCanvasMemory(&m, d)
	return m, nil
}

// PatchCardMemory changes one card's notes; a card left with none is removed.
func (l *Library) PatchCardMemory(ctx context.Context, id, card string, p CardMemoryPatch) (CanvasMemory, error) {
	return l.PatchDeskCardMemory(ctx, id, card, p, nil, nil)
}

// The callback records both images before the write while entities still owns
// the card. It can reject a changed preimage without mutating learner work.
func (l *Library) PatchDeskCardMemory(ctx context.Context, id, card string, p CardMemoryPatch, restore *CardMemory, guard func(CardMemory, CardMemory) error) (CanvasMemory, error) {
	if !canvas.ValidStudyID(card) {
		return CanvasMemory{}, ErrStudyInvalid
	}
	defer l.entities.Acquire(l.boardKey(id))()
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return CanvasMemory{}, err
	}
	defer root.Close()
	ref, err := l.canvasRefLocked(ctx, root, id)
	if err != nil {
		return CanvasMemory{}, err
	}
	d, err := canvas.ReadStudy(root, ref.dir)
	if err != nil {
		return CanvasMemory{}, err
	}
	if !slices.ContainsFunc(d.Objects, func(o StudyObject) bool { return o.ID == card }) && !slices.ContainsFunc(d.PluginObjects, func(o pluginfabric.CanvasObject) bool { return o.ID == card }) {
		return CanvasMemory{}, os.ErrNotExist
	}
	m, err := canvas.ReadCanvasMemory(root, ref.dir)
	if err != nil {
		return m, err
	}
	// Detached cards may return through task undo. Keep their private entries on disk.
	c := m.Cards[card]
	if p.Summary != nil {
		c.Summary = *p.Summary
	}
	if p.Mastery != nil {
		c.Mastery = *p.Mastery
	}
	if p.OpenQuestions != nil {
		c.OpenQuestions = *p.OpenQuestions
	}
	if !canvas.ValidCardMemory(c) {
		return m, ErrStudyInvalid
	}
	c.UpdatedAt = time.Now().Unix()
	if restore != nil {
		c = *restore
	}
	if c.Empty() {
		c = CardMemory{}
	}
	if guard != nil {
		if err = guard(m.Cards[card], c); err != nil {
			return m, err
		}
	}
	if reflect.DeepEqual(m.Cards[card], c) {
		canvas.ProjectCanvasMemory(&m, d)
		return m, nil
	}
	if c.Empty() {
		delete(m.Cards, card)
	} else {
		m.Cards[card] = c
	}
	m.Revision++
	if err = canvas.WriteCanvasMemory(root, ref.dir, m); err != nil {
		return m, err
	}
	canvas.ProjectCanvasMemory(&m, d)
	return m, nil
}
