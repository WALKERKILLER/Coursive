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
	d, err := l.NotebookCanvas(t.Context(), n.ID, nil)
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
		out, err := l.ImportCanvasAsset(t.Context(), "nb:"+n.ID, name, bytes.NewReader(input), true)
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
	d, err = l.NotebookCanvas(t.Context(), n.ID, &d)
	if err != nil {
		t.Fatal(err)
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
	if _, err := l.ImportCanvasAsset(t.Context(), "nb:"+n.ID, "broken.docx", strings.NewReader("invalid document"), true); !errors.Is(err, ErrStudyInvalid) {
		t.Fatal("invalid upload was accepted", err)
	}
}
