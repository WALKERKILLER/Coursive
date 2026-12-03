package library

import (
	"bytes"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
)

func TestWholeRecordingRetryKeepsOneOriginal(t *testing.T) {
	l, _ := reviewFixture(t)
	body := bytes.Repeat([]byte("class recording"), 2048)
	entries := make([]StudyImport, 2)
	errs := make([]error, 2)
	var wg sync.WaitGroup
	for i := range entries {
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			entries[i], errs[i] = l.ImportStudyModule(t.Context(), "one", "课.mp4", bytes.NewReader(body))
		}(i)
	}
	wg.Wait()
	for _, err := range errs {
		if err != nil {
			t.Fatal(err)
		}
	}
	a, b := entries[0].Objects[0], entries[1].Objects[0]
	if a.ID == b.ID || a.Source != b.Source || a.DocumentID != b.DocumentID || a.Type != "video" {
		t.Fatal(a, b)
	}
	p := filepath.Join(l.Root, filepath.FromSlash(a.Source))
	whole, err := os.ReadFile(p)
	if err != nil || !bytes.Equal(whole, body) {
		t.Fatal("recording changed", err)
	}
	body[0] ^= 1
	if err = os.WriteFile(p, body, 0600); err != nil {
		t.Fatal(err)
	}
	body[0] ^= 1
	if _, err = l.ImportStudyModule(t.Context(), "one", "课.mp4", bytes.NewReader(body)); !errors.Is(err, ErrStudyConflict) {
		t.Fatal("modified original reused", err)
	}
}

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
		out, err := l.ImportNotebookAsset(t.Context(), n.ID, name, bytes.NewReader(input), true)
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
	ctx := WithNotebook(t.Context(), n.ID)
	view, err := l.StudyContext(ctx, n.ID, StudyContextRequest{Objects: ids, Revision: d.Revision})
	if err != nil || len(view.Sources) != len(expected) {
		t.Fatal(view, err)
	}
	for _, source := range view.Sources {
		if want := expected[source.Label]; want == "" || !strings.Contains(source.Text, want) || source.Availability != "text" {
			t.Fatalf("missing context from %s: %q (%s)", source.Label, source.Text, source.Availability)
		}
	}
	if _, err := l.ImportNotebookAsset(t.Context(), n.ID, "broken.docx", strings.NewReader("invalid document"), true); !errors.Is(err, ErrStudyInvalid) {
		t.Fatal("invalid upload was accepted", err)
	}
}

func TestNotebookPassageConversationUsesOnlyThisBoard(t *testing.T) {
	l, _ := reviewFixture(t)
	n, err := l.CreateNotebook(t.Context(), "自己的画布", "")
	if err != nil {
		t.Fatal(err)
	}
	ctx := WithNotebook(t.Context(), n.ID)
	d, err := l.StudyCanvas(ctx, n.ID)
	if err != nil {
		t.Fatal(err)
	}
	b := StudyObject{ID: "book", Type: "text", Layer: "main", W: 400, H: 200, Text: "abcdef"}
	a := StudyAnchor{ID: "passage", ObjectID: b.ID, WorkspaceID: n.ID, Kind: "text", Start: 1, End: 3, Quote: "bc"}
	thread := StudyObject{ID: "thread", Type: "conversation", Layer: "main", W: 320, H: 180, ConversationID: "chat", Sources: []StudyAnchor{a}}
	d.Objects = append(d.Objects, b, thread)
	d.Version = 8
	d, err = l.NotebookCanvas(ctx, n.ID, &d)
	if err != nil {
		t.Fatal(err)
	}
	req := StudyContextRequest{Revision: d.Revision, Objects: []string{b.ID}, Selection: StudySelection{ObjectID: b.ID, Start: 1, End: 3}}
	out, err := l.StudyContext(ctx, n.ID, req)
	if err != nil || len(out.Sources) != 1 || out.Sources[0].Text != "bc" {
		t.Fatal(out, err)
	}
	req.IncludeVideo = true
	if _, err = l.StudyContext(ctx, n.ID, req); !errors.Is(err, ErrStudyInvalid) {
		t.Fatal("accessed a lecture timeline", err)
	}
	thread.Sources[0].WorkspaceID = "other"
	d.Objects[1] = thread
	if _, err = l.NotebookCanvas(ctx, n.ID, &d); !errors.Is(err, ErrStudyInvalid) {
		t.Fatal("accepted a foreign source", err)
	}
	chat, err := l.StudyConversation(ctx, n.ID, "chat", nil)
	if err != nil {
		t.Fatal(err)
	}
	chat.Draft = "详细解释"
	if _, err = l.StudyConversation(ctx, n.ID, "chat", &chat); err != nil {
		t.Fatal(err)
	}
	again, err := l.StudyConversation(ctx, n.ID, "chat", nil)
	if err != nil || again.Draft != chat.Draft {
		t.Fatal(again, err)
	}
}
