package library

import (
	"context"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/canvas"
	"github.com/walkerkiller/coursive/daemon/internal/canvasfiles"
)

type deletedFixture struct {
	*testing.T
	lib *Library
	ctx context.Context
	id  string
}

func newDeletedFixture(t *testing.T) deletedFixture {
	lib, ctx := newTestLibrary(t)
	nb, err := lib.CreateCanvas(ctx, "删除测试", nil)
	if err != nil {
		t.Fatal(err)
	}
	return deletedFixture{t, lib, ctx, nb.ID}
}

func (f deletedFixture) edit(change func(*canvas.StudyDocument)) canvas.StudyDocument {
	f.Helper()
	raw := strings.TrimPrefix(f.id, "nb:")
	d, err := f.lib.NotebookCanvas(f.ctx, raw, nil)
	if err != nil {
		f.Fatal(err)
	}
	if change == nil {
		return d
	}
	change(&d)
	if d, err = f.lib.NotebookCanvas(f.ctx, raw, &d); err != nil {
		f.Fatal(err)
	}
	return d
}

func (f deletedFixture) remove(cards ...string) {
	f.Helper()
	f.edit(func(d *canvas.StudyDocument) {
		gone := func(id string) bool { return slices.Contains(cards, id) }
		d.Objects = slices.DeleteFunc(d.Objects, func(o canvas.StudyObject) bool { return gone(o.ID) })
		d.Strokes = slices.DeleteFunc(d.Strokes, func(s canvas.StudyStroke) bool { return gone(s.Anchor) })
		d.Connections = slices.DeleteFunc(d.Connections, func(c canvas.StudyConnection) bool { return gone(c.From) || gone(c.To) })
	})
}

func (f deletedFixture) list(offset int) canvas.DeletedCards {
	f.Helper()
	out, err := f.lib.Boards.DeletedCards(f.ctx, f.id, offset)
	if err != nil {
		f.Fatal(err)
	}
	return out
}

func (f deletedFixture) restore(card, revision, request, layer string) (canvas.RestoredCard, error) {
	return f.lib.Boards.RestoreCard(f.ctx, f.id, card, canvas.RestoreCard{Revision: revision, RequestID: request, Layer: layer})
}

// material writes a file into the canvas's own space and returns its path.
func (f deletedFixture) material(file string) string {
	f.Helper()
	graph := f.lib.Native.Snapshot()
	board := graph.Canvases[f.id]
	space := graph.Spaces[board.SpaceID]
	name := filepath.Join(f.lib.Root, filepath.FromSlash(space.Dir()), "materials", file)
	if err := os.MkdirAll(filepath.Dir(name), 0o700); err != nil {
		f.Fatal(err)
	}
	if err := os.WriteFile(name, []byte("png"), 0o600); err != nil {
		f.Fatal(err)
	}
	return name
}

func textCard(id, layer string) canvas.StudyObject {
	return canvas.StudyObject{ID: id, Type: "text", Layer: layer, Title: "卡片 " + id, Text: "正文 " + id, W: 200, H: 100}
}

func ink(id, card, layer string) canvas.StudyStroke {
	return canvas.StudyStroke{ID: id, Layer: layer, Anchor: card, Tool: "pen", Color: 0xff000000, Width: 2, Points: [][3]float64{{1, 2, .5}, {3, 4, .5}}}
}

func cardIDs(d canvas.StudyDocument) (ids []string) {
	for _, o := range d.Objects {
		ids = append(ids, o.ID)
	}
	return ids
}

func TestRestoreDeletedCardWithInkAndConnection(t *testing.T) {
	f := newDeletedFixture(t)
	f.edit(func(d *canvas.StudyDocument) {
		for _, id := range []string{"a", "b", "c"} {
			d.Objects = append(d.Objects, textCard(id, "main"))
		}
	})
	// Ink and connections drawn after the card was last written.
	f.edit(func(d *canvas.StudyDocument) {
		d.Strokes = append(d.Strokes, ink("ink-b", "b", "main"), ink("ink-c", "c", "main"))
		d.Connections = append(d.Connections,
			canvas.StudyConnection{ID: "ab", From: "a", To: "b"}, canvas.StudyConnection{ID: "bc", From: "b", To: "c"})
	})
	f.remove("b")
	time.Sleep(2 * time.Millisecond)
	f.remove("c")
	list := f.list(0)
	if len(list.Cards) != 2 || list.More || list.Cards[0].ID != "c" || list.Cards[1].ID != "b" || list.Cards[1].Title != "卡片 b" || list.Cards[1].Type != "text" || list.Cards[1].DeletedAt == 0 {
		t.Fatalf("%+v", list)
	}
	revision := list.Cards[1].Revision
	first, err := f.restore("b", revision, "request", "")
	if err != nil {
		t.Fatal(err)
	}
	d := f.edit(nil)
	if !slices.Equal(cardIDs(d), []string{"a", "b"}) || d.Objects[1].Text != "正文 b" || d.BaseHash != first.BaseHash {
		t.Fatalf("%+v", d.Objects)
	}
	if len(d.Strokes) != 1 || d.Strokes[0].ID != "ink-b" || len(d.Connections) != 1 || d.Connections[0].ID != "ab" {
		t.Fatal(d.Strokes, d.Connections)
	}
	again, err := f.restore("b", revision, "request", "")
	if err != nil || again != first || len(f.edit(nil).Objects) != 2 {
		t.Fatal(again, err)
	}
	if _, err = f.restore("b", revision, "another", ""); !errors.Is(err, canvas.ErrStudyConflict) {
		t.Fatal(err)
	}
	if list = f.list(0); len(list.Cards) != 1 || list.Cards[0].ID != "c" {
		t.Fatalf("%+v", list)
	}
	// Deleted again, the list names the later deletion once.
	f.remove("b")
	if list = f.list(0); len(list.Cards) != 2 || list.Cards[0].ID != "b" {
		t.Fatalf("%+v", list)
	}
	if _, err = f.restore("b", list.Cards[0].Revision, "third", ""); err != nil {
		t.Fatal(err)
	}
}

func TestRestoreDeletedCardWithoutItsLayer(t *testing.T) {
	f := newDeletedFixture(t)
	f.edit(func(d *canvas.StudyDocument) {
		d.Layers = append(d.Layers, canvas.StudyLayer{ID: "old", Name: "旧", Visible: true}, canvas.StudyLayer{ID: "last", Name: "新", Visible: true})
		d.Objects = append(d.Objects, textCard("a", "old"), textCard("b", "old"))
		d.Strokes = append(d.Strokes, ink("ink-a", "a", "old"))
	})
	f.edit(func(d *canvas.StudyDocument) {
		d.Objects, d.Strokes = nil, nil
		d.Layers = slices.DeleteFunc(d.Layers, func(l canvas.StudyLayer) bool { return l.ID == "old" })
	})
	for _, c := range f.list(0).Cards {
		active := map[string]string{"a": "main", "b": "gone too"}[c.ID]
		if _, err := f.restore(c.ID, c.Revision, "r", active); err != nil {
			t.Fatal(err)
		}
	}
	d := f.edit(nil)
	layers := map[string]string{}
	for _, o := range d.Objects {
		layers[o.ID] = o.Layer
	}
	if layers["a"] != "main" || layers["b"] != "last" || d.Strokes[0].Layer != "main" {
		t.Fatal(layers, d.Strokes)
	}
}

func TestDeletedCardsPageAndRefusals(t *testing.T) {
	f := newDeletedFixture(t)
	if list := f.list(0); list.Cards == nil || len(list.Cards) != 0 || list.More {
		t.Fatalf("%+v", list)
	}
	var ids []string
	f.edit(func(d *canvas.StudyDocument) {
		for i := range 53 {
			ids = append(ids, fmt.Sprint("card-", i))
			d.Objects = append(d.Objects, textCard(ids[i], "main"))
		}
	})
	f.remove(ids...)
	one, two := f.list(0), f.list(50)
	if len(one.Cards) != 50 || !one.More || len(two.Cards) != 3 || two.More || len(f.list(90).Cards) != 0 {
		t.Fatal(len(one.Cards), one.More, len(two.Cards), two.More)
	}
	if _, err := f.restore("card-1", "not a revision", "r", ""); !errors.Is(err, canvas.ErrStudyInvalid) {
		t.Fatal(err)
	}
	if _, err := f.restore("card-1", strings.Repeat("a", 64), "r", ""); !errors.Is(err, os.ErrNotExist) {
		t.Fatal(err)
	}
	if _, err := f.restore("never", one.Cards[0].Revision, "r", ""); !errors.Is(err, os.ErrNotExist) {
		t.Fatal(err)
	}
}

func TestRestoreDeletedCardWhoseMaterialIsGone(t *testing.T) {
	f := newDeletedFixture(t)
	name := f.material("图.png")
	f.edit(func(d *canvas.StudyDocument) {
		d.Objects = append(d.Objects, canvas.StudyObject{ID: "image", Type: "image", Layer: "main", Path: "materials/图.png", W: 200, H: 100})
	})
	f.remove("image")
	if err := os.Remove(name); err != nil {
		t.Fatal(err)
	}
	card := f.list(0).Cards[0]
	if _, err := f.restore("image", card.Revision, "r", ""); err != nil {
		t.Fatal(err)
	}
	if d := f.edit(nil); len(d.Objects) != 1 || d.Objects[0].Path != "materials/图.png" {
		t.Fatalf("%+v", d.Objects)
	}
}

func TestCanvasSavesWhileAMaterialIsMissing(t *testing.T) {
	f := newDeletedFixture(t)
	name := f.material("图.png")
	image := canvas.StudyObject{ID: "image", Type: "image", Layer: "main", Path: "materials/图.png", W: 200, H: 100}
	f.edit(func(d *canvas.StudyDocument) { d.Objects = append(d.Objects, image) })
	if err := os.Remove(name); err != nil {
		t.Fatal(err)
	}
	f.edit(func(d *canvas.StudyDocument) { d.Objects = append(d.Objects, textCard("a", "main")) })
	// A card cannot name a file that was never there.
	d := f.edit(nil)
	image.ID, image.Path = "other", "materials/没有.png"
	d.Objects = append(d.Objects, image)
	if _, err := f.lib.NotebookCanvas(f.ctx, strings.TrimPrefix(f.id, "nb:"), &d); !errors.Is(err, canvas.ErrStudyInvalid) {
		t.Fatal(err)
	}
}

func TestDeletedCardsLeaveOutOldDeletions(t *testing.T) {
	root, err := os.OpenRoot(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer root.Close()
	if err = root.Mkdir(canvasfiles.Directory, 0o700); err != nil {
		t.Fatal(err)
	}
	parts, err := root.OpenRoot(canvasfiles.Directory)
	if err != nil {
		t.Fatal(err)
	}
	defer parts.Close()
	view := canvasfiles.View{}
	for i, cards := range []string{`{"id":"a","type":"text"},{"id":"b","type":"text"}`, `{"id":"b","type":"text"}`, ``} {
		body := `{"version":8,"layers":[{"id":"main"}],"objects":[` + cards + `]}`
		if view, err = canvasfiles.SaveRevision(parts, view, []byte(body), int64(100*(i+1))); err != nil {
			t.Fatal(err)
		}
	}
	for since, want := range map[int64]int{100: 2, 200: 2, 201: 1, 301: 0} {
		if cards, more, err := canvasfiles.DeletedCards(root, since, 0, 50); err != nil || more || len(cards) != want {
			t.Fatal(since, cards, more, err)
		}
	}
}
