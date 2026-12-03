package library

import (
	"bytes"
	"context"
	"errors"
	"github.com/walkerkiller/coursive/daemon/internal/pdftest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/walkerkiller/coursive/daemon/internal/store"
)

func TestUnifiedCanvasLegacyMetadataAndLocalViewport(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	n, err := l.CreateCanvas(ctx, "legacy", []string{"os"}, "")
	if err != nil {
		t.Fatal(err)
	}
	dir := filepath.Join(l.Root, "notebooks", strings.TrimPrefix(n.ID, "nb:"))
	if err = os.WriteFile(filepath.Join(dir, "notebook.json"), []byte(`{"id":"`+strings.TrimPrefix(n.ID, "nb:")+`","title":"legacy","course_id":"os"}`), 0600); err != nil {
		t.Fatal(err)
	}
	for _, id := range []string{n.ID, "lec:one"} {
		h, err := l.resolveCanvas(ctx, id)
		if err != nil {
			t.Fatal(err)
		}
		h.Root.Close()
		if len(h.meta.PackIDs) != 1 || h.meta.PackIDs[0] != "os" {
			t.Fatal(h)
		}
	}
	if err := l.Store.UpsertCourse(ctx, store.Course{ID: "math", Title: "Math"}); err != nil {
		t.Fatal(err)
	}
	packs := []string{"math", "os"}
	s, err := l.PatchCanvas(ctx, n.ID, CanvasPatch{PackIDs: &packs})
	if err != nil || s.PackIDs[0] != "math" {
		t.Fatal(s, err)
	}
	list, err := l.notebooks("os", readableNotebook)
	if err != nil || len(list) != 1 || list[0].CourseID != "math" {
		t.Fatal(list, err)
	}
	before, err := os.ReadFile(filepath.Join(dir, "study-canvas.json"))
	if err != nil {
		t.Fatal(err)
	}
	v, err := l.CanvasViewport(ctx, n.ID, nil)
	if err != nil {
		t.Fatal(err)
	}
	v.Camera.X = 123
	if _, err = l.CanvasViewport(ctx, n.ID, &v); err != nil {
		t.Fatal(err)
	}
	got, err := l.CanvasViewport(ctx, n.ID, nil)
	if err != nil || got.Camera.X != 123 {
		t.Fatal(got, err)
	}
	after, err := os.ReadFile(filepath.Join(dir, "study-canvas.json"))
	if err != nil || !bytes.Equal(before, after) {
		t.Fatal("viewport mutated the shared document", err)
	}
	link := filepath.Join(dir, "viewport.local.json")
	if err = os.Remove(link); err != nil {
		t.Fatal(err)
	}
	if err = os.Symlink("study-canvas.json", link); err != nil {
		t.Skip(err)
	}
	for _, next := range []*CanvasViewport{nil, &v} {
		if _, err = l.CanvasViewport(ctx, n.ID, next); !errors.Is(err, ErrStudyInvalid) {
			t.Fatal("symlink", err)
		}
	}
}

func TestDamagedViewportFallsBackWithoutRewritingNotebook(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	n, err := l.CreateCanvas(ctx, "local view", []string{"os"}, "")
	if err != nil {
		t.Fatal(err)
	}
	d, err := l.CanvasDocument(ctx, n.ID, nil)
	if err != nil {
		t.Fatal(err)
	}
	d.Camera = StudyCamera{X: 31, Y: -17, Z: 1.25}
	if _, err = l.CanvasDocument(ctx, n.ID, &d); err != nil {
		t.Fatal(err)
	}
	dir := filepath.Join(l.Root, "notebooks", strings.TrimPrefix(n.ID, "nb:"))
	docPath := filepath.Join(dir, "study-canvas.json")
	viewPath := filepath.Join(dir, "viewport.local.json")
	before, err := os.ReadFile(docPath)
	if err != nil {
		t.Fatal(err)
	}
	for _, raw := range []string{"", `{"camera":`, `null`, `[]`, `{"camera":{"x":"bad","z":1}}`, `{"camera":{"z":9}}`, `{"camera":{"z":1},"dock_state":{"agent":{"edge":"invalid"}}}`} {
		if err := os.WriteFile(viewPath, []byte(raw), 0600); err != nil {
			t.Fatal(err)
		}
		view, err := l.CanvasViewport(ctx, n.ID, nil)
		if err != nil || view.Camera != d.Camera {
			t.Errorf("viewport %q: got %v, %v", raw, view, err)
		}
		after, err := os.ReadFile(viewPath)
		if err != nil || string(after) != raw {
			t.Fatal("viewport changed on read", err)
		}
	}
	if err := os.WriteFile(viewPath, bytes.Repeat([]byte{' '}, (128<<10)+1), 0600); err != nil {
		t.Fatal(err)
	}
	if _, err := l.CanvasViewport(ctx, n.ID, nil); !errors.Is(err, ErrStudyLimit) {
		t.Fatalf("oversized viewport: %v", err)
	}
	after, err := os.ReadFile(docPath)
	if err != nil || !bytes.Equal(before, after) {
		t.Fatal("shared document changed on read", err)
	}
}

func TestUnifiedCanvasTwoPacksAndConversation(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	if err := l.Store.UpsertCourse(ctx, store.Course{ID: "math", Title: "Math"}); err != nil {
		t.Fatal(err)
	}
	if err := l.Store.UpsertLectures(ctx, []store.Lecture{{ID: "two", CourseID: "math", Title: "math"}}); err != nil {
		t.Fatal(err)
	}
	if _, _, _, err := l.EnsureLecture(ctx, "two"); err != nil {
		t.Fatal(err)
	}
	lec, err := l.Store.Lecture(ctx, "two")
	if err != nil {
		t.Fatal(err)
	}
	source := lec.Dir + "/example.txt"
	if err = os.WriteFile(filepath.Join(l.Root, source), []byte("evidence from second pack"), 0600); err != nil {
		t.Fatal(err)
	}
	n, err := l.CreateCanvas(ctx, "review", []string{"os", "math"}, "")
	if err != nil {
		t.Fatal(err)
	}
	imp, err := l.ImportCanvasMaterial(ctx, n.ID, source)
	if err != nil {
		t.Fatal(err)
	}
	d, err := l.CanvasDocument(ctx, n.ID, nil)
	if err != nil {
		t.Fatal(err)
	}
	d.Objects = append(d.Objects, imp.Objects...)
	card := StudyObject{ID: "answer", Type: "aside", Layer: "main", W: 320, H: 240, ConversationID: "chat"}
	d.Objects = append(d.Objects, card)
	d, err = l.CanvasDocument(ctx, n.ID, &d)
	if err != nil {
		t.Fatal(err)
	}
	c, err := l.CanvasConversation(ctx, n.ID, "chat", nil)
	if err != nil {
		t.Fatal(err)
	}
	c.Draft = "question"
	if _, err = l.CanvasConversation(ctx, n.ID, "chat", &c); err != nil {
		t.Fatal(err)
	}
	got, err := l.CanvasConversation(ctx, n.ID, "chat", nil)
	if err != nil || got.Draft != c.Draft {
		t.Fatal(got, err)
	}
	contextResult, err := l.CanvasContext(ctx, n.ID, StudyContextRequest{Revision: d.Revision, Objects: []string{imp.Objects[0].ID}})
	if err != nil || len(contextResult.Sources) == 0 {
		t.Fatal(contextResult, err)
	}
	restricted, err := l.CreateCanvas(ctx, "other", []string{"os"}, "")
	if err != nil {
		t.Fatal(err)
	}
	if _, err = l.ImportCanvasMaterial(ctx, restricted.ID, source); !errors.Is(err, ErrStudyInvalid) {
		t.Fatal("unauthorized pack", err)
	}
}

func TestNotebookImportsPagedPDFFromSecondPack(t *testing.T) {
	pdftest.RequirePagedRenderer(t)
	l, _ := reviewFixture(t)
	ctx := context.Background()
	if err := l.Store.UpsertCourse(ctx, store.Course{ID: "second", Title: "second"}); err != nil {
		t.Fatal(err)
	}
	if err := l.Store.UpsertLectures(ctx, []store.Lecture{{ID: "two", CourseID: "second", Title: "two"}}); err != nil {
		t.Fatal(err)
	}
	if _, _, _, err := l.EnsureLecture(ctx, "two"); err != nil {
		t.Fatal(err)
	}
	lec, err := l.Store.Lecture(ctx, "two")
	if err != nil {
		t.Fatal(err)
	}
	source := lec.Dir + "/paper.pdf"
	pdftest.WriteTwoPagePDF(t, filepath.Join(l.Root, source))
	s, err := l.CreateCanvas(ctx, "", []string{"os", "second"}, "")
	if err != nil {
		t.Fatal(err)
	}
	imp, err := l.ImportCanvasMaterial(ctx, s.ID, source)
	if err != nil {
		t.Fatal(err)
	}
	if len(imp.Objects) != 1 || imp.Objects[0].Type != "pdf" {
		t.Fatal(imp)
	}
	d, err := l.CanvasDocument(ctx, s.ID, nil)
	if err != nil {
		t.Fatal(err)
	}
	d.Objects = append(d.Objects, imp.Objects...)
	if _, err = l.CanvasDocument(ctx, s.ID, &d); err != nil {
		t.Fatal(err)
	}
	page, err := l.CanvasPDFPage(ctx, s.ID, imp.Objects[0].Source, 2)
	if err != nil || !strings.Contains(page.Text, "Second page") {
		t.Fatal(page.Text, err)
	}
}

func TestCanvasInitialFilesPublishTogether(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	lec, err := l.Store.Lecture(ctx, "one")
	if err != nil {
		t.Fatal(err)
	}
	source := lec.Dir + "/input.txt"
	if err = os.WriteFile(filepath.Join(l.Root, source), []byte("source text"), 0600); err != nil {
		t.Fatal(err)
	}
	for _, id := range []string{"", "one"} {
		if _, err = l.CreateCanvas(ctx, "", []string{"os"}, id, source, lec.Dir+"/missing.pdf"); err == nil {
			t.Fatal("accepted missing material")
		}
		created, err := l.CreateCanvas(ctx, "", []string{"os"}, id, source)
		if err != nil {
			t.Fatal(err)
		}
		d, err := l.CanvasDocument(ctx, created.ID, nil)
		if err != nil {
			t.Fatal(err)
		}
		card := d.Objects[len(d.Objects)-1]
		if card.Text != "source text" || card.OriginalPath != source {
			t.Fatal(card)
		}
	}
	list, err := l.ListCanvases(ctx, "", "", 0)
	if err != nil || len(list) != 2 {
		t.Fatal(list, err)
	}
}

func TestNotebookMetadataSymlinkCannotSelectPacks(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	n, err := l.CreateCanvas(ctx, "test", []string{"os"}, "")
	if err != nil {
		t.Fatal(err)
	}
	dir := filepath.Join(l.Root, "notebooks", strings.TrimPrefix(n.ID, "nb:"))
	if err = os.Rename(filepath.Join(dir, "notebook.json"), filepath.Join(dir, "alias.json")); err != nil {
		t.Fatal(err)
	}
	if err = os.Symlink("alias.json", filepath.Join(dir, "notebook.json")); err != nil {
		t.Skip(err)
	}
	if _, err = l.CanvasDocument(ctx, n.ID, nil); !errors.Is(err, ErrStudyInvalid) {
		t.Fatalf("metadata symlink: %v", err)
	}
}

func TestDiscardNewCanvasRechecksOnExit(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	for _, kind := range []string{"empty", "renamed", "card", "ink", "draft"} {
		canvas, err := l.CreateCanvas(ctx, "", nil, "")
		if err != nil {
			t.Fatal(err)
		}
		d, err := l.CanvasDocument(ctx, canvas.ID, nil)
		if err != nil {
			t.Fatal(err)
		}
		switch kind {
		case "renamed":
			title := "Review"
			_, err = l.PatchCanvas(ctx, canvas.ID, CanvasPatch{Title: &title})
		case "card":
			d.Objects = append(d.Objects, StudyObject{ID: "note", Type: "markdown", Layer: "main", W: 200, H: 200})
			_, err = l.CanvasDocument(ctx, canvas.ID, &d)
		case "ink":
			d.Strokes = append(d.Strokes, StudyStroke{ID: "ink", Layer: "main", Tool: "pen", Width: 2, Points: [][3]float64{{1, 2, .4}, {3, 4, .6}}})
			_, err = l.CanvasDocument(ctx, canvas.ID, &d)
		case "draft":
			h, e := l.resolveCanvas(ctx, canvas.ID)
			if e != nil {
				t.Fatal(e)
			}
			err = h.Root.Mkdir(h.Dir+"/study-drafts", 0700)
			h.Root.Close()
		}
		if err != nil {
			t.Fatalf("%s: %v", kind, err)
		}
		err = l.DiscardEmptyCanvas(ctx, canvas.ID)
		if kind == "empty" {
			if err != nil {
				t.Fatal(err)
			}
		} else if !errors.Is(err, ErrStudyConflict) {
			t.Fatalf("%s: %v", kind, err)
		}
	}
}

func TestAttachMaterialMountsPackAndKeepsExistingCards(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	n, err := l.CreateCanvas(ctx, "Existing", nil, "")
	if err != nil {
		t.Fatal(err)
	}
	lecture, err := l.Store.Lecture(ctx, "one")
	if err != nil {
		t.Fatal(err)
	}
	source := lecture.Dir + "/attach.txt"
	if err = os.WriteFile(filepath.Join(l.Root, source), []byte("Hello"), 0600); err != nil {
		t.Fatal(err)
	}
	for i := 0; i < 2; i++ {
		if _, err = l.AttachCanvasMaterial(ctx, n.ID, "os", source); err != nil {
			t.Fatal(err)
		}
	}
	if _, err = l.AttachCanvasMaterial(ctx, n.ID, "os", lecture.Dir+"/missing.txt"); err == nil {
		t.Fatal("missing material accepted")
	}
	d, err := l.CanvasDocument(ctx, n.ID, nil)
	if err != nil || len(d.Objects) != 2 || d.Objects[0].ID == d.Objects[1].ID || d.Objects[1].X <= d.Objects[0].X {
		t.Fatal(d.Objects, err)
	}
}

func TestSplitNotebookIsIsolatedFromActiveCanvases(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	good, _ := memoryCanvas(t, l, "Active", nil)
	n, err := l.CreateCanvas(ctx, "未命名画布", nil, "")
	if err != nil {
		t.Fatal(err)
	}
	id := n.ID
	dir := filepath.Join(l.Root, "notebooks", strings.TrimPrefix(n.ID, "nb:"))
	main := filepath.Join(dir, "study-canvas.json")
	doc, err := os.ReadFile(main)
	if err != nil {
		t.Fatal(err)
	}
	if err = os.Remove(main); err != nil {
		t.Fatal(err)
	}
	blank, err := l.CanvasDocument(ctx, id, nil)
	if err != nil || len(blank.Layers) != 1 || len(blank.Objects) != 0 || blank.Camera.Z != 1 {
		t.Fatalf("new, empty notebook: %+v, %v", blank, err)
	}
	parts := filepath.Join(dir, "study-parts")
	if err := os.Mkdir(parts, 0700); err != nil {
		t.Fatal(err)
	}
	original := filepath.Join(parts, "original")
	if err := os.WriteFile(original, []byte("legacy contents"), 0600); err != nil {
		t.Fatal(err)
	}
	for _, next := range []*StudyDocument{nil, &blank} {
		if _, err := l.CanvasDocument(ctx, id, next); !errors.Is(err, ErrStudyInvalid) {
			t.Fatalf("split document opened or saved: %v", err)
		}
	}
	list, err := l.ListCanvases(ctx, "", "", 100)
	if err != nil || len(list) != 1 || list[0].ID != good {
		t.Fatalf("catalog: %+v, %v", list, err)
	}
	if err := l.DiscardEmptyCanvas(ctx, id); err == nil {
		t.Fatal("discarded split notebook")
	}
	if _, err := os.Stat(main); !os.IsNotExist(err) {
		t.Fatalf("a blank document was published: %v", err)
	}
	if err := os.WriteFile(main, doc, 0600); err != nil {
		t.Fatal(err)
	}
	if _, err := l.CanvasDocument(ctx, id, nil); err != nil {
		t.Fatalf("canonical document beside retired data: %v", err)
	}
	if err := l.DeleteCanvas(ctx, id); !errors.Is(err, ErrStudyConflict) {
		t.Fatalf("delete with archived files: %v", err)
	}
	if raw, err := os.ReadFile(original); err != nil || string(raw) != "legacy contents" {
		t.Fatal("original file changed", err)
	}
}
