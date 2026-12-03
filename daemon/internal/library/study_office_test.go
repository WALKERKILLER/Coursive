package library

import (
	"bytes"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestNotebookOfficeAndTranscriptKeepOriginal(t *testing.T) {
	l, _ := reviewFixture(t)
	n, err := l.CreateNotebook(t.Context(), "review", "")
	if err != nil {
		t.Fatal(err)
	}
	d, err := l.CanvasDocument(t.Context(), "nb:"+n.ID, nil)
	if err != nil {
		t.Fatal(err)
	}
	expected := map[string]string{
		"sample.doc":   "PCB 保存进程上下文",
		"sample.docx":  "PCB 保存进程上下文",
		"slides.ppt":   "进程调度：PCB",
		"slides.pptx":  "进程调度：PCB",
		"captions.srt": "原转写",
		"captions.vtt": "原转写",
	}
	var ids []string
	for name, want := range expected {
		input := []byte(want)
		isOffice := strings.HasPrefix(name, "sample") || strings.HasPrefix(name, "slides")
		if isOffice {
			input, err = os.ReadFile(filepath.Join("testdata", "study-office", name))
			if err != nil {
				t.Fatal(name, err)
			}
		}
		out, err := l.ImportCanvasAsset(t.Context(), "nb:"+n.ID, name, bytes.NewReader(input))
		if err != nil {
			t.Fatal(name, err)
		}
		o := out.Objects[0]
		if isOffice {
			data, err := os.ReadFile(filepath.Join(l.Root, o.Source))
			if err != nil || !bytes.Equal(data, input) || o.Generation != "office-original" {
				t.Fatal(name, "original was not preserved", err)
			}
		}
		if !strings.Contains(o.Text, want) {
			t.Fatalf("%s missing %q in %q", name, want, o.Text)
		}
		if strings.HasPrefix(name, "slides") && strings.Index(o.Text, "内存管理：TLB") <= strings.Index(o.Text, want) {
			t.Fatalf("%s does not preserve slide order: %q", name, o.Text)
		}
		if name == "sample.doc" {
			// A previously imported card can still resolve its original.
			o.Text = ""
		}
		d.Objects = append(d.Objects, o)
		ids = append(ids, o.ID)
	}
	d, err = l.CanvasDocument(t.Context(), "nb:"+n.ID, &d)
	if err != nil {
		t.Fatal(err)
	}
	for _, o := range d.Objects {
		if o.Title != "sample.doc" {
			continue
		}
		before := d.Revision
		original, err := l.CanvasCardOriginal(t.Context(), "nb:"+n.ID, o.ID)
		if err != nil || original.Body == nil || !strings.Contains(*original.Body, expected[o.Title]) {
			t.Fatalf("preview: %v %v", original, err)
		}
		stored, err := l.CanvasDocument(t.Context(), "nb:"+n.ID, nil)
		if err != nil || stored.Revision != before || stored.Objects[cardIndex(stored, o.ID)].Text != "" {
			t.Fatal("preview changed the canvas", err)
		}
	}
	view, err := l.CanvasContext(t.Context(), "nb:"+n.ID, StudyContextRequest{Objects: ids, Revision: d.Revision})
	if err != nil || len(view.Sources) != len(expected) {
		t.Fatal(view, err)
	}
	for _, source := range view.Sources {
		if want := expected[source.Label]; want == "" || !strings.Contains(source.Text, want) || source.Availability != "text" {
			t.Fatalf("missing context from %s: %q (%s)", source.Label, source.Text, source.Availability)
		}
	}
	if _, err := l.ImportCanvasAsset(t.Context(), "nb:"+n.ID, "broken.docx", strings.NewReader("invalid document")); !errors.Is(err, ErrStudyInvalid) {
		t.Fatal("invalid upload was accepted", err)
	}
}

func TestGenericFileCardKeepsBytesWhenRemoved(t *testing.T) {
	l, _ := reviewFixture(t)
	book, err := l.CreateNotebook(t.Context(), "Files", "")
	if err != nil {
		t.Fatal(err)
	}
	canvas := "nb:" + book.ID
	d, err := l.CanvasDocument(t.Context(), "nb:"+book.ID, nil)
	if err != nil {
		t.Fatal(err)
	}
	for _, item := range []struct {
		name string
		data []byte
	}{
		{"example.go", []byte("package example\n")}, {"archive.zip", []byte{0x50, 0x4b, 0x03, 0x04}},
		{"LICENSE", nil}, {"recording.flac", []byte("fLaC")}, {"notes.xlsx", []byte("workbook")},
	} {
		out, err := l.ImportCanvasAsset(t.Context(), canvas, item.name, bytes.NewReader(item.data))
		if err != nil {
			t.Fatal(err)
		}
		card := out.Objects[0]
		if card.Type != "file" || card.Generation != "" || card.Title != item.name ||
			card.Source != card.Path || card.Text != "" {
			t.Fatalf("wrong fallback: %+v", card)
		}
		d.Objects = append(d.Objects, card)
		d, err = l.CanvasDocument(t.Context(), "nb:"+book.ID, &d)
		if err != nil {
			t.Fatal(err)
		}
		selection, err := l.CanvasContext(t.Context(), canvas, StudyContextRequest{Revision: d.Revision, Objects: []string{card.ID}})
		if err != nil || len(selection.Sources) != 1 {
			t.Fatalf("select file card: %+v %v", selection, err)
		}
		source := selection.Sources[0]
		if source.Availability != "file_metadata" || source.Text != "" || source.Kind != "file" || !validStudyAnchor(source.Anchor) {
			t.Fatalf("wrong file metadata: %+v", source)
		}
		original, err := l.CanvasCardOriginal(t.Context(), canvas, card.ID)
		if err != nil || original.Source != card.Source || original.Size != int64(len(item.data)) || original.Body != nil {
			t.Fatalf("wrong original for %s: %+v %v", item.name, original, err)
		}
		d.Objects = d.Objects[:len(d.Objects)-1]
		d, err = l.CanvasDocument(t.Context(), "nb:"+book.ID, &d)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := l.CanvasCardOriginal(t.Context(), canvas, card.ID); !errors.Is(err, os.ErrNotExist) {
			t.Fatal(err)
		}
		stored, err := os.ReadFile(filepath.Join(l.Root, original.Source))
		if err != nil || !bytes.Equal(stored, item.data) {
			t.Fatalf("lost original: %v", err)
		}
	}
}
