package library

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
)

func TestReadingAnAsideLeavesFilesAloneAndChecksItsStoredID(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := t.Context()
	lec, err := l.Store.Lecture(ctx, "one")
	if err != nil {
		t.Fatal(err)
	}
	dir := filepath.Join(l.Root, lec.Dir, "study-conversations")
	empty, err := l.CanvasConversation(ctx, "lec:one", "aside", nil)
	if err != nil || empty.ID != "aside" || empty.Revision != 0 {
		t.Fatal(empty, err)
	}
	if _, err := os.Stat(dir); !errors.Is(err, os.ErrNotExist) {
		t.Errorf("opening an empty conversation created its directory: %v", err)
	}
	empty.Draft = "my draft"
	if _, err := l.CanvasConversation(ctx, "lec:one", "aside", &empty); err != nil {
		t.Fatal(err)
	}
	body, err := os.ReadFile(filepath.Join(dir, "aside.json"))
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "other.json"), body, 0600); err != nil {
		t.Fatal(err)
	}
	if _, err := l.CanvasConversation(ctx, "lec:one", "other", nil); !errors.Is(err, ErrStudyInvalid) {
		t.Fatalf("a renamed sidecar was accepted as another conversation: %v", err)
	}
	original, err := l.CanvasConversation(ctx, "lec:one", "aside", nil)
	if err != nil || original.Draft != "my draft" || original.Revision != 1 {
		t.Fatal(original, err)
	}
}

func TestStoredConversationReadsOnlyTheExplicitRecordingWindow(t *testing.T) {
	for _, name := range []string{"selected", "implicit", "disabled", "hidden", "replaced"} {
		t.Run(name, func(t *testing.T) {
			l, _ := reviewFixture(t)
			ctx := t.Context()
			doc, err := l.CanvasDocument(ctx, "lec:one", nil)
			if err != nil {
				t.Fatal(err)
			}
			switch name {
			case "hidden":
				doc.Layers = append(doc.Layers, StudyLayer{ID: "hidden", Name: "Hidden"})
				doc.Objects[0].Layer = "hidden"
			case "replaced":
				doc.Objects[0].Type = "markdown"
				doc.Objects[0].SourceLectureID = ""
			}
			if _, err = l.CanvasDocument(ctx, "lec:one", &doc); err != nil {
				t.Fatal(err)
			}
			lec, err := l.Store.Lecture(ctx, "one")
			if err != nil {
				t.Fatal(err)
			}
			objects := `["lecture"]`
			if name == "implicit" {
				objects = "[]"
			}
			raw := fmt.Sprintf(`{"version":2,"revision":1,"id":"thread","draft":"keep","turns":[{"id":"old","question":"Q","answer":"[[e:1]]","state":"done","result":{"sources":[{"id":"lecture-video"}]}}],"query":{"objects":%s,"include_video":%t,"video_ms":530000,"from_ms":520000,"to_ms":540000,"video_ranges":{"lecture":[1000,2000]}}}`, objects, name != "disabled")
			dir := filepath.Join(l.Root, lec.Dir, "study-conversations")
			if err := os.MkdirAll(dir, 0700); err != nil {
				t.Fatal(err)
			}
			file := filepath.Join(dir, "thread.json")
			if err := os.WriteFile(file, []byte(raw), 0600); err != nil {
				t.Fatal(err)
			}
			c, err := l.CanvasConversation(ctx, "lec:one", "thread", nil)
			if err != nil {
				t.Fatal(err)
			}
			kept := name == "selected"
			if slices.Contains(c.Query.Objects, "lecture") != kept || (len(c.Query.VideoRanges) != 0) != kept || (len(c.Query.ObjectVideoMs) != 0) != kept {
				t.Fatalf("wrong binding: %+v", c.Query)
			}
			if kept && (c.Query.ObjectVideoMs["lecture"] != 530000 || !slices.Equal(c.Query.VideoRanges["lecture"], []int64{520000, 540000})) {
				t.Fatalf("lost reviewed times: %+v", c.Query)
			}
			if c.Draft != "keep" || len(c.Turns) != 1 || c.Turns[0].Answer != "[[e:1]]" || string(c.Turns[0].Result) != `{"sources":[{"id":"lecture-video"}]}` {
				t.Fatalf("lost history: %+v", c)
			}
			b, err := os.ReadFile(file)
			if err != nil || !bytes.Equal(b, []byte(raw)) {
				t.Fatalf("read changed sidecar: %v", err)
			}
			c.Draft = "new draft"
			if _, err := l.CanvasConversation(ctx, "lec:one", "thread", &c); err != nil {
				t.Fatal(err)
			}
			resumed, err := l.CanvasConversation(ctx, "lec:one", "thread", nil)
			if err != nil || resumed.Draft != "new draft" || len(resumed.Turns) != 1 || resumed.Turns[0].Answer != c.Turns[0].Answer || !bytes.Equal(resumed.Turns[0].Result, c.Turns[0].Result) {
				t.Fatalf("saving a new draft changed the historical answer or references: %+v, %v", resumed, err)
			}

		})
	}
}

func TestStudyConversationIsolationCASAndDocumentLink(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	before, e := l.CanvasDocument(ctx, "lec:one", nil)
	if e != nil {
		t.Fatal(e)
	}
	before, e = l.CanvasDocument(ctx, "lec:one", &before)
	if e != nil {
		t.Fatal(e)
	}
	lec, _ := l.Store.Lecture(ctx, "one")
	file := filepath.Join(l.Root, lec.Dir, "study-canvas.json")
	original, _ := os.ReadFile(file)
	for _, id := range []string{"first", "second"} {
		c, e := l.CanvasConversation(ctx, "lec:one", id, nil)
		if e != nil {
			t.Fatal(e)
		}
		c.Draft = "only " + id
		c.Turns = []StudyTurn{{ID: "turn", Question: "question " + id, Answer: "answer", State: "done", ContextKey: id}}
		saved, e := l.CanvasConversation(ctx, "lec:one", id, &c)
		if e != nil || saved.Revision != 1 {
			t.Fatal(e, saved)
		}
		c.Revision = 0
		if _, e = l.CanvasConversation(ctx, "lec:one", id, &c); !errors.Is(e, ErrStudyConflict) {
			t.Fatal("stale chat overwrote history", e)
		}
	}
	first, e := l.CanvasConversation(ctx, "lec:one", "first", nil)
	if e != nil || first.Draft != "only first" {
		t.Fatal(e, first)
	}
	if _, e = l.CanvasConversation(ctx, "lec:one", "../escape", nil); e == nil {
		t.Fatal("accepted traversal")
	}
	afterChat, err := os.ReadFile(file)
	if err != nil || string(afterChat) != string(original) {
		t.Fatal("chat changed canvas document", err)
	}
	before.Objects = append(before.Objects, StudyObject{ID: "chat", Type: "aside", ConversationID: "first", Layer: "main", W: 520, H: 620, Title: "AI"})
	if _, e = l.CanvasDocument(ctx, "lec:one", &before); e != nil {
		t.Fatal(e)
	}
	reopened, e := l.CanvasDocument(ctx, "lec:one", nil)
	if e != nil || reopened.Objects[1].ConversationID != "first" {
		t.Fatal(e, reopened)
	}
}
func TestCourseMaterialScopeAndOriginalBytes(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	lec, _ := l.Store.Lecture(ctx, "one")
	source := filepath.Join(l.Root, lec.Dir, "material.txt")
	if e := os.MkdirAll(filepath.Dir(source), 0700); e != nil {
		t.Fatal(e)
	}
	original := []byte("Original UTF-8 learning material")
	if e := os.WriteFile(source, original, 0600); e != nil {
		t.Fatal(e)
	}
	rel := filepath.ToSlash(filepath.Join(lec.Dir, "material.txt"))
	catalog, e := l.CourseCatalog(ctx, lec.CourseID)
	if e != nil {
		t.Fatal(e)
	}
	found := false
	for _, it := range catalog {
		if it.Path == rel {
			found = true
		}
		if it.CourseID != lec.CourseID {
			t.Fatal("cross-course leak")
		}
	}
	if !found {
		t.Fatal("missing material", lec)
	}
	out, e := l.ImportCanvasMaterial(ctx, "lec:one", rel)
	if e != nil {
		t.Fatal(e)
	}
	if out.Objects[0].Text != string(original) || out.Objects[0].SourceLectureID != "one" {
		t.Fatal(out)
	}
	b, _ := os.ReadFile(source)
	if string(b) != string(original) {
		t.Fatal("original modified")
	}
	for _, p := range []string{"../../secret.txt", "courses/not-in-course/material.txt"} {
		if _, e = l.ImportCanvasMaterial(ctx, "lec:one", p); e == nil {
			t.Fatal("accepted foreign reference")
		}
	}
}
func TestStudyContextIndependentTextSelections(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	d, _ := l.CanvasDocument(ctx, "lec:one", nil)
	d.Objects = append(d.Objects, StudyObject{ID: "a", Type: "markdown", Layer: "main", W: 400, H: 300, Text: "one two"}, StudyObject{ID: "b", Type: "markdown", Layer: "main", W: 400, H: 300, Text: "three four"})
	d, e := l.CanvasDocument(ctx, "lec:one", &d)
	if e != nil {
		t.Fatal(e)
	}
	out, e := l.CanvasContext(ctx, "lec:one", StudyContextRequest{Revision: d.Revision, Objects: []string{"a", "b"}, Selections: map[string]StudySelection{"a": {ObjectID: "a", Start: 4, End: 7}, "b": {ObjectID: "b", Start: 0, End: 5}}})
	if e != nil {
		t.Fatal(e)
	}
	if len(out.Sources) != 2 || out.Sources[0].Text != "two" || out.Sources[1].Text != "three" {
		t.Fatal(out)
	}
	for _, s := range out.Sources {
		if strings.Contains(s.ID, "lecture") {
			t.Fatal("unselected video was included")
		}
	}
}

func TestStudyConversationValidatesGroundedResults(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	anchor := `{"id":"object-pdf","object_id":"pdf","kind":"pdf","page":2,"start":4,"end":12}`
	save := func(id, result string) error {
		c, e := l.CanvasConversation(ctx, "lec:one", id, nil)
		if e != nil {
			t.Fatal(e)
		}
		c.Turns = []StudyTurn{{ID: "turn", Question: "q", Answer: "a", State: "done", Result: json.RawMessage(result)}}
		_, e = l.CanvasConversation(ctx, "lec:one", id, &c)
		return e
	}
	good := `{"schema_version":2,"sources":[],"evidence":[{"id":"e1","source_id":"object-pdf","kind":"exact_text","status":"verified","label":"第 2 页","anchor":` + anchor + `}],"suggestions":[{"kind":"open_source","evidence_id":"e1"},{"kind":"ask_followup","text":"再举一个例子"}]}`
	if e := save("good", good); e != nil {
		t.Fatal("valid grounded result rejected", e)
	}
	if e := save("legacy", `{"sources":[{"anything":true}]}`); e != nil {
		t.Fatal("legacy result rejected", e)
	}
	fp := strings.Repeat("a", 64)
	course := func(source string) string {
		return `{"schema_version":2,"evidence":[{"id":"e1","source_id":"course-x","kind":"exact_text","status":"verified","anchor":{"id":"x","kind":"text","start":3,"end":9,"quote":"原文"},"course_source":` + source + `}]}`
	}
	if e := save("course", course(`{"id":"x","path":"a/b.md","offset_unit":"rune","offset":3,"end":9,"fingerprint":"`+fp+`"}`)); e != nil {
		t.Fatal("course evidence rejected", e)
	}
	for name, source := range map[string]string{
		"course text kept": `{"id":"x","path":"a/b.md","offset_unit":"rune","offset":3,"end":5,"text":"原文","fingerprint":"` + fp + `"}`,
		"course escape":    `{"id":"x","path":"../b.md","offset_unit":"rune","offset":3,"end":9,"fingerprint":"` + fp + `"}`,
		"course utf16":     `{"id":"x","path":"a/b.md","offset_unit":"utf16","offset":3,"end":9,"fingerprint":"` + fp + `"}`,
	} {
		if e := save("bad", course(source)); !errors.Is(e, ErrStudyInvalid) {
			t.Fatal(name, "accepted", e)
		}
	}
	for name, result := range map[string]string{
		"retired outline":   `{"outline_proposal":{"version":1}}`,
		"unknown kind":      `{"schema_version":2,"evidence":[{"id":"e1","kind":"guess","status":"verified","anchor":` + anchor + `}]}`,
		"unknown status":    `{"schema_version":2,"evidence":[{"id":"e1","kind":"exact_text","status":"likely","anchor":` + anchor + `}]}`,
		"duplicate id":      `{"schema_version":2,"evidence":[{"id":"e1","kind":"exact_text","status":"verified","anchor":` + anchor + `},{"id":"e1","kind":"exact_text","status":"verified","anchor":` + anchor + `}]}`,
		"bad id":            `{"schema_version":2,"evidence":[{"id":"x1","kind":"exact_text","status":"verified","anchor":` + anchor + `}]}`,
		"bad anchor":        `{"schema_version":2,"evidence":[{"id":"e1","kind":"exact_text","status":"verified","anchor":{"id":"object-pdf","object_id":"pdf","kind":"pdf","start":9,"end":2}}]}`,
		"unissued jump":     `{"schema_version":2,"suggestions":[{"kind":"open_source","evidence_id":"e9"}]}`,
		"action suggestion": `{"schema_version":2,"suggestions":[{"kind":"delete_card","text":"x"}]}`,
		"too many":          `{"schema_version":2,"suggestions":[{"kind":"ask_followup","text":"a"},{"kind":"ask_followup","text":"b"},{"kind":"ask_followup","text":"c"}]}`,
		"future schema":     `{"schema_version":3}`,
	} {
		if e := save("bad", result); !errors.Is(e, ErrStudyInvalid) {
			t.Fatal(name, "accepted", e)
		}
	}
	many := make([]string, 25)
	for i := range many {
		many[i] = fmt.Sprintf(`{"id":"e%d","kind":"exact_text","status":"verified","anchor":%s}`, i+1, anchor)
	}
	if err := save("over-budget", `{"schema_version":2,"evidence":[`+strings.Join(many, ",")+`]}`); !errors.Is(err, ErrStudyInvalid) {
		t.Fatal("accepted more than 24 evidence entries", err)
	}
}
