package library

import (
	"context"
	"errors"
	"github.com/walkerkiller/coursive/daemon/internal/pdftest"
	"math"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"
)

func TestStudyPopplerRealPDF(t *testing.T) {
	pdftest.RequirePoppler(t)
	dir := t.TempDir()
	source := filepath.Join(dir, "source.pdf")
	pdftest.WriteTwoPagePDF(t, source)
	ctx, cancel := context.WithTimeout(t.Context(), 30*time.Second)
	defer cancel()
	for i, text := range []string{"Canvas PDF first page", "Second page learning material"} {
		p, err := renderStudyPopplerPage(ctx, source, dir, i+1)
		if err != nil || p.Count != 2 || len(p.Boxes) == 0 {
			t.Fatalf("page %d with bounded word geometry: %+v, %v", i+1, p, err)
		}
		if !strings.Contains(p.Text, text) || p.Width > 1400 || p.Height > 1400 || p.Width*p.Height < 1 {
			t.Fatalf("page %d content or bounds", i+1)
		}
		if st, err := os.Stat(filepath.Join(dir, p.File)); err != nil || st.Size() < 500 {
			t.Fatalf("page %d missing raster", i+1)
		}
	}
	if _, err := studyPDFCommand(ctx, "pdfinfo", filepath.Join(dir, "missing.pdf")); err == nil || strings.Contains(err.Error(), dir) {
		t.Fatal("PDF failures must redact filesystem paths")
	}
}

func TestStageStudyPDFKeepsValidatedBytesAndLimit(t *testing.T) {
	const bytes = "%PDF-1.7"
	dir := filepath.Join(t.TempDir(), "中文 目录")
	if err := os.Mkdir(dir, 0700); err != nil {
		t.Fatal(err)
	}
	if _, err := stageStudyPDF(strings.NewReader(bytes), dir, int64(len(bytes))-1); !errors.Is(err, ErrStudyLimit) {
		t.Fatalf("oversize copy must fail: %v", err)
	}
	file, err := stageStudyPDF(strings.NewReader(bytes), dir, int64(len(bytes)))
	if err != nil {
		t.Fatal(err)
	}
	if _, err = stageStudyPDF(strings.NewReader("different"), dir, 20); !errors.Is(err, os.ErrExist) {
		t.Fatalf("second copy replaced a staged PDF: %v", err)
	}
	got, err := os.ReadFile(file)
	if err != nil || string(got) != bytes {
		t.Fatalf("wrong staged input: %q, %v", got, err)
	}
}

func TestStudyPDFMissingToolsAndOutputBound(t *testing.T) {
	t.Setenv("PATH", t.TempDir())
	_, err := renderStudyPopplerPage(t.Context(), "source.pdf", t.TempDir(), 1)
	if err == nil || !strings.Contains(err.Error(), "设置 → 诊断") {
		t.Fatal("missing dependency must provide a setup action")
	}
	var output limitedPDFOutput
	if _, err := output.Write(make([]byte, 1<<20)); err != nil {
		t.Fatal(err)
	}
	if _, err := output.Write([]byte("x")); err != ErrStudyLimit || output.Len() != 1<<20 {
		t.Fatal("oversized subprocess output was retained")
	}
}

func TestStudyPDFPageLimitBeforeRasterization(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("the Poppler fixture uses POSIX shell executables")
	}
	dir := t.TempDir()
	marker := filepath.Join(dir, "rendered")
	for _, name := range []string{"pdfinfo", "pdftoppm", "pdftotext"} {
		body := "#!/bin/sh\nprintf 'Pages: 5001\\n'\n"
		if name != "pdfinfo" {
			body = "#!/bin/sh\nprintf x > '" + marker + "'\n"
		}
		if err := os.WriteFile(filepath.Join(dir, name), []byte(body), 0700); err != nil {
			t.Fatal(err)
		}
	}
	t.Setenv("PATH", dir)
	if _, err := renderStudyPopplerPage(t.Context(), "source.pdf", dir, 1); !errors.Is(err, ErrStudyLimit) {
		t.Fatal("oversized PDF was not rejected")
	}
	if _, err := os.Stat(marker); !os.IsNotExist(err) {
		t.Fatal("oversized PDF was rasterized before checking the page count")
	}
}

func TestStudyPagedPDFRealSelectionAndRestore(t *testing.T) {
	pdftest.RequirePagedRenderer(t)
	l, _ := reviewFixture(t)
	ctx := t.Context()
	source := filepath.Join(t.TempDir(), "two.pdf")
	pdftest.WriteTwoPagePDF(t, source)
	f, e := os.Open(source)
	if e != nil {
		t.Fatal(e)
	}
	defer f.Close()
	out, e := l.ImportCanvasAsset(ctx, "lec:one", "two.pdf", f)
	if e != nil {
		t.Fatal(e)
	}
	if len(out.Objects) != 1 || out.Objects[0].Type != "pdf" || out.Objects[0].PageCount != 2 || len(out.Objects[0].TextBoxes) == 0 {
		t.Fatal("not a paged document with real text geometry", out)
	}
	first := out.Objects[0]
	if _, e = os.Stat(filepath.Join(l.Root, filepath.Dir(first.Path), "page-2.png")); !os.IsNotExist(e) {
		t.Fatal("second page rendered eagerly", e)
	}
	d, _ := l.CanvasDocument(ctx, "lec:one", nil)
	d.Objects = append(d.Objects, first)
	d, e = l.CanvasDocument(ctx, "lec:one", &d)
	if e != nil {
		t.Fatal(e)
	}
	second, e := l.CanvasPDFPage(ctx, "lec:one", first.Source, 2)
	if e != nil || !strings.Contains(second.Text, "Second") || len(second.Boxes) == 0 {
		t.Fatal(e, second)
	}
	context, e := l.CanvasContext(ctx, "lec:one", StudyContextRequest{Revision: d.Revision, Objects: []string{first.ID}, ObjectPages: map[string]int{first.ID: 2}, Selection: StudySelection{ObjectID: first.ID, Start: 0, End: 6}})
	if e != nil || len(context.Sources) != 1 || context.Sources[0].Text != "Second" || context.Sources[0].Anchor.Page != 2 {
		t.Fatal(e, context)
	}
	if context.Sources[0].Anchor.Kind != "pdf" {
		t.Fatal("paged PDF anchor cannot be persisted", context.Sources[0].Anchor.Kind)
	}
	// Box a region around "page learning" on the second page from its real text geometry.
	var words []StudyTextBox
	for _, b := range second.Boxes {
		if w, _ := studySlice(second.Text, b.Start, b.End); w == "page" || w == "learning" {
			words = append(words, b)
		}
	}
	if len(words) != 2 {
		t.Fatal("fixture words not found", second.Boxes)
	}
	x0, y0 := math.Min(words[0].X, words[1].X), math.Min(words[0].Y, words[1].Y)
	x1, y1 := math.Max(words[0].X+words[0].W, words[1].X+words[1].W), math.Max(words[0].Y+words[0].H, words[1].Y+words[1].H)
	region := []float64{x0 - .002, y0 - .002, x1 - x0 + .004, y1 - y0 + .004}
	boxed, e := l.CanvasContext(ctx, "lec:one", StudyContextRequest{Revision: d.Revision, Objects: []string{first.ID}, ObjectPages: map[string]int{first.ID: 2}, Selection: StudySelection{ObjectID: first.ID, Region: region}})
	if e != nil || len(boxed.Sources) != 1 || boxed.Sources[0].Text != "page learning" || boxed.Sources[0].Availability != "text" || boxed.Sources[0].Anchor.Start != words[0].Start || boxed.Sources[0].Anchor.End != words[1].End {
		t.Fatal("region did not read the words under it", e, boxed)
	}
	blank, e := l.CanvasContext(ctx, "lec:one", StudyContextRequest{Revision: d.Revision, Objects: []string{first.ID}, ObjectPages: map[string]int{first.ID: 2}, Selection: StudySelection{ObjectID: first.ID, Region: []float64{.05, .9, .1, .05}}})
	if e != nil || len(blank.Sources) != 1 || blank.Sources[0].Text != "" || blank.Sources[0].Availability != "vision_required" {
		t.Fatal("blank region invented text", e, blank)
	}
	note := StudyObject{ID: "excerpt", Type: "markdown", Layer: first.Layer, W: 300, H: 200, Text: "Selected page", Sources: []StudyAnchor{context.Sources[0].Anchor}}
	d.Objects = append(d.Objects, note)
	if _, e = l.CanvasDocument(ctx, "lec:one", &d); e != nil {
		t.Fatal("PDF source reference rejected on save", e)
	}
	if _, e = l.CanvasPDFPage(ctx, "lec:one", first.Source, 3); e == nil {
		t.Fatal("accepted out-of-range page")
	}
}

func TestDetachedPDFPageKeepsItsSourceAndInkThroughAFork(t *testing.T) {
	pdftest.RequirePagedRenderer(t)
	l, _ := reviewFixture(t)
	ctx := t.Context()
	const sourceCanvas = "lec:one"
	source := filepath.Join(t.TempDir(), "lecture.pdf")
	pdftest.WriteTwoPagePDF(t, source)
	file, err := os.Open(source)
	if err != nil {
		t.Fatal(err)
	}
	defer file.Close()
	material, err := l.ImportCanvasAsset(ctx, sourceCanvas, "lecture.pdf", file)
	if err != nil {
		t.Fatal(err)
	}
	card := material.Objects[0]
	page, err := l.CanvasPDFPage(ctx, sourceCanvas, card.Source, 2)
	if err != nil {
		t.Fatal(err)
	}
	card.ID, card.PageOnly, card.Page, card.Path = "detached", true, 2, page.File
	card.Text = "stale local preview"
	doc, err := l.CanvasDocument(ctx, sourceCanvas, nil)
	if err != nil {
		t.Fatal(err)
	}
	doc.Objects = append(doc.Objects, card)
	doc.Strokes = append(doc.Strokes, StudyStroke{ID: "ink", Anchor: card.ID, Layer: "main", Page: 2,
		Tool: "pen", Width: 2, Points: [][3]float64{{10, 20, .4}, {25, 35, .7}}})
	doc, err = l.CanvasDocument(ctx, sourceCanvas, &doc)
	if err != nil {
		t.Fatal(err)
	}
	destination, _ := memoryCanvas(t, l, "Fork", nil)
	fork, err := l.ForkCard(ctx, destination, ForkRequest{SourceCanvasID: sourceCanvas, SourceCardID: card.ID})
	if err != nil || !fork.Card.PageOnly || fork.Card.Page != 2 || fork.Card.Source == card.Source {
		t.Fatalf("forked page lost its independent source: %+v, %v", fork.Card, err)
	}
	for canvas, id := range map[string]string{sourceCanvas: card.ID, destination: fork.Card.ID} {
		current, err := l.CanvasDocument(ctx, canvas, nil)
		if err != nil {
			t.Fatal(err)
		}
		inkFound := false
		for _, stroke := range current.Strokes {
			if stroke.Anchor == id && stroke.Page == 2 && len(stroke.Points) == 2 && stroke.Points[1][2] == .7 {
				inkFound = true
			}
		}
		q := StudyContextRequest{Revision: current.Revision, Objects: []string{id}, Selection: StudySelection{ObjectID: id, End: 6}}
		cited, err := l.CanvasContext(ctx, canvas, q)
		if !inkFound || err != nil || len(cited.Sources) != 1 || cited.Sources[0].Anchor.Page != 2 || cited.Sources[0].Anchor.Quote != "Second" {
			t.Fatalf("detached page evidence or ink: %+v, %v", cited, err)
		}
		q.ObjectPages = map[string]int{id: 1}
		if _, err := l.CanvasContext(ctx, canvas, q); !errors.Is(err, ErrStudyInvalid) {
			t.Fatalf("fixed-page reference admitted another page: %v", err)
		}
	}
}

func TestNotebookPagedPDFImportSaveAndReopen(t *testing.T) {
	pdftest.RequirePagedRenderer(t)
	l, _ := reviewFixture(t)
	ctx := t.Context()
	book, e := l.CreateNotebook(ctx, "Notes", "")
	if e != nil {
		t.Fatal(e)
	}
	other, e := l.CreateNotebook(ctx, "Other", "")
	if e != nil {
		t.Fatal(e)
	}
	source := filepath.Join(t.TempDir(), "sample.pdf")
	pdftest.WriteTwoPagePDF(t, source)
	f, e := os.Open(source)
	if e != nil {
		t.Fatal(e)
	}
	defer f.Close()
	imported, e := l.ImportCanvasAsset(ctx, "nb:"+book.ID, "sample.pdf", f)
	if e != nil {
		t.Fatal(e)
	}
	if len(imported.Objects) != 1 {
		t.Fatal(imported)
	}
	card := imported.Objects[0]
	if card.Type != "pdf" || card.PageCount != 2 {
		t.Fatal(card)
	}
	doc, e := l.CanvasDocument(ctx, "nb:"+book.ID, nil)
	if e != nil {
		t.Fatal(e)
	}
	doc.Objects = append(doc.Objects, card)
	saved, e := l.CanvasDocument(ctx, "nb:"+book.ID, &doc)
	if e != nil {
		t.Fatal(e)
	}
	reopened, e := l.CanvasDocument(ctx, "nb:"+book.ID, nil)
	if e != nil || reopened.Revision != saved.Revision || len(reopened.Objects) != 1 || reopened.Objects[0].Source != card.Source {
		t.Fatal(e, reopened)
	}
	second, e := l.CanvasPDFPage(ctx, "nb:"+book.ID, card.Source, 2)
	if e != nil || !strings.Contains(second.Text, "Second") {
		t.Fatal(e, second)
	}
	if _, e = l.CanvasPDFPage(ctx, "nb:"+other.ID, card.Source, 2); !errors.Is(e, ErrStudyInvalid) {
		t.Fatal("cross-notebook read", e)
	}
	foreign, e := l.CanvasDocument(ctx, "nb:"+other.ID, nil)
	if e != nil {
		t.Fatal(e)
	}
	foreign.Objects = append(foreign.Objects, card)
	if _, e = l.CanvasDocument(ctx, "nb:"+other.ID, &foreign); !errors.Is(e, ErrStudyInvalid) {
		t.Fatal("cross-notebook save", e)
	}
}
