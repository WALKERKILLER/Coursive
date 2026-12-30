package canvas

import (
	"context"
	"encoding/json"
	"errors"
	"os"
	"slices"
	"sync"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/canvasfiles"
)

const (
	deletedCardAge  = 30 * 24 * time.Hour
	deletedCardPage = 50
)

var ErrCardOnCanvas = errors.New("这张卡片已在画布上")

type DeletedCards struct {
	Cards []canvasfiles.DeletedCard `json:"cards"`
	More  bool                      `json:"more"`
}

// RestoreCard names a card in an earlier revision. Layer is where the card
// goes if its own layer is gone.
type RestoreCard struct {
	Revision  string `json:"revision"`
	RequestID string `json:"request_id"`
	Layer     string `json:"layer,omitempty"`
}

type RestoredCard struct {
	Card     string `json:"card"`
	BaseHash string `json:"base_hash"`
}

// restoredCards answers a repeated request without a second card.
type restoredCards struct {
	sync.Mutex
	keys []string
	done map[string]RestoredCard
}

func (h *restoredCards) find(key string) (RestoredCard, bool) {
	h.Lock()
	defer h.Unlock()
	r, ok := h.done[key]
	return r, ok
}

func (h *restoredCards) remember(key string, r RestoredCard) {
	h.Lock()
	defer h.Unlock()
	if h.done == nil {
		h.done = map[string]RestoredCard{}
	}
	h.keys, h.done[key] = append(h.keys, key), r
	if len(h.keys) > 64 {
		delete(h.done, h.keys[0])
		h.keys = h.keys[1:]
	}
}

// DeletedCards lists what was deleted from a canvas in the last 30 days. The
// limit is on the list: older cards stay in the history.
func (l *Service) DeletedCards(ctx context.Context, id string, offset int) (DeletedCards, error) {
	out := DeletedCards{Cards: []canvasfiles.DeletedCard{}}
	r, err := os.OpenRoot(l.Root)
	if err != nil {
		return out, err
	}
	defer r.Close()
	defer l.Entities.Acquire(l.boardKey(id))()
	ref, err := l.CanvasRefLocked(ctx, r, id)
	if err != nil {
		return out, err
	}
	board, err := r.OpenRoot(ref.Dir)
	if err != nil {
		return out, err
	}
	defer board.Close()
	cards, more, err := canvasfiles.DeletedCards(board, time.Now().Add(-deletedCardAge).UnixMilli(), offset, deletedCardPage)
	if errors.Is(err, canvasfiles.ErrIncomplete) {
		return out, errors.Join(ErrStudyConflict, err)
	}
	if err == nil && cards != nil {
		out.Cards = cards
	}
	out.More = more
	return out, err
}

// RestoreCard puts a deleted card back as a new revision, with its ink and
// with the connections whose other end still exists.
func (l *Service) RestoreCard(ctx context.Context, id, card string, q RestoreCard) (RestoredCard, error) {
	if !ValidStudyID(card) || !ValidStudyID(q.RequestID) || q.Revision == "" {
		return RestoredCard{}, ErrStudyInvalid
	}
	r, err := os.OpenRoot(l.Root)
	if err != nil {
		return RestoredCard{}, err
	}
	defer r.Close()
	defer l.Entities.Acquire(l.boardKey(id))()
	key := id + "\x00" + card + "\x00" + q.RequestID
	if done, ok := l.restored.find(key); ok {
		return done, nil
	}
	b, err := l.transferBoard(ctx, r, id)
	if err != nil {
		return RestoredCard{}, err
	}
	if slices.ContainsFunc(b.Objects, func(o StudyObject) bool { return o.ID == card }) {
		return RestoredCard{}, ErrCardOnCanvas
	}
	old, err := studyAt(r, b.Dir, q.Revision)
	if err != nil {
		return RestoredCard{}, err
	}
	at := slices.IndexFunc(old.Objects, func(o StudyObject) bool { return o.ID == card })
	if at < 0 {
		return RestoredCard{}, os.ErrNotExist
	}
	putBack(&b.StudyDocument, old, at, q.Layer)
	lecture := ""
	if b.kind == "lecture" {
		lecture = b.raw
	}
	saved, err := l.saveStudyDecision(ctx, r, b.Dir, lecture, b.StudyDocument, old.Objects[at:at+1], nil)
	if err != nil {
		return RestoredCard{}, err
	}
	done := RestoredCard{Card: card, BaseHash: saved.BaseHash}
	l.restored.remember(key, done)
	return done, nil
}

func studyAt(r *os.Root, dir, revision string) (StudyDocument, error) {
	var d StudyDocument
	board, err := r.OpenRoot(dir)
	if err != nil {
		return d, err
	}
	defer board.Close()
	view, err := canvasfiles.Export(board, revision)
	switch {
	case errors.Is(err, canvasfiles.ErrInvalid):
		return d, ErrStudyInvalid
	case errors.Is(err, canvasfiles.ErrIncomplete):
		return d, os.ErrNotExist
	case err != nil:
		return d, err
	}
	return d, json.Unmarshal(view.Document, &d)
}

// putBack adds the card at an index of old to d. Anything whose own layer is
// gone goes to layer, or to the top one.
func putBack(d *StudyDocument, old StudyDocument, at int, layer string) {
	object := old.Objects[at]
	card := object.ID
	layers := map[string]bool{}
	for _, a := range d.Layers {
		layers[a.ID] = true
	}
	if !layers[layer] {
		layer = d.Layers[len(d.Layers)-1].ID
	}
	place := func(own string) string {
		if layers[own] {
			return own
		}
		return layer
	}
	ends, slots := map[string]bool{card: true}, map[string]int{}
	for i, o := range d.Objects {
		ends[o.ID], slots[o.ID] = true, i
	}
	for _, o := range d.PluginObjects {
		ends[o.ID] = true
	}
	present := map[string]bool{}
	for _, s := range d.Strokes {
		ends[s.ID], present[s.ID] = true, true
	}

	object.Layer = place(object.Layer)
	if _, ok := slots[object.SectionID]; !ok {
		object.SectionID = ""
	}
	// Above the nearest card that was below it.
	slot := 0
	for i := at - 1; i >= 0; i-- {
		if s, ok := slots[old.Objects[i].ID]; ok {
			slot = s + 1
			break
		}
	}
	d.Objects = slices.Insert(d.Objects, slot, object)

	back := map[string]bool{card: true}
	for _, s := range old.Strokes {
		if s.Anchor != card || present[s.ID] {
			continue
		}
		s.Layer = place(s.Layer)
		d.Strokes = append(d.Strokes, s)
		ends[s.ID], back[s.ID] = true, true
	}
	for _, g := range old.InkBeautify {
		if !slices.ContainsFunc(g.SourceStrokeIDs, func(id string) bool { return !back[id] }) {
			g.LayerID = place(g.LayerID)
			d.InkBeautify = append(d.InkBeautify, g)
		}
	}
	links := map[string]bool{}
	for _, c := range d.Connections {
		links[c.ID] = true
	}
	for _, c := range old.Connections {
		if (back[c.From] || back[c.To]) && ends[c.From] && ends[c.To] && !links[c.ID] {
			d.Connections = append(d.Connections, c)
		}
	}
	d.Version = max(d.Version, old.Version)
}
