package library

import (
	"bytes"
	"context"
	"database/sql"
	"errors"
	"os"
	"testing"

	"github.com/walkerkiller/coursive/daemon/internal/store"
)

func TestExternalCardTextFollowsNoteAcrossSearchAndEvidence(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	doc, err := l.CanvasDocument(ctx, "lec:one", nil)
	if err != nil {
		t.Fatal(err)
	}
	note, err := l.SaveNote(ctx, store.Note{ID: "lesson-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", Title: "Source", LectureID: "one", Body: "firstparagraph"})
	if err != nil {
		t.Fatal(err)
	}
	for _, id := range []string{"first", "second"} {
		doc.Objects = append(doc.Objects, StudyObject{ID: id, Type: "markdown", NoteID: note.ID, Layer: "main", W: 240, H: 160})
	}
	doc, err = l.CanvasDocument(ctx, "lec:one", &doc)
	if err != nil {
		t.Fatal(err)
	}
	lecture, err := l.Store.Lecture(ctx, "one")
	if err != nil {
		t.Fatal(err)
	}
	raw, err := os.ReadFile(l.Abs(lecture.Dir + "/study-canvas.json"))
	if err != nil || bytes.Contains(raw, []byte(note.Body)) || !bytes.Contains(raw, []byte(note.ID)) {
		t.Fatalf("expected only the note reference on disk: %v", err)
	}
	invalid := doc
	invalid.Objects = append([]StudyObject(nil), doc.Objects...)
	invalid.Objects[cardIndex(doc, "first")].Text = note.Body
	if _, err := l.CanvasDocument(ctx, "lec:one", &invalid); !errors.Is(err, ErrStudyInvalid) {
		t.Fatalf("accepted an embedded copy of the referenced note: %v", err)
	}
	check := func(body string) {
		t.Helper()
		result, err := l.CanvasContext(ctx, "lec:one", StudyContextRequest{Revision: doc.Revision, Objects: []string{"first", "second"}})
		if err != nil || len(result.Sources) != 2 {
			t.Fatalf("context: %+v %v", result, err)
		}
		for _, s := range result.Sources {
			if s.Anchor.DocumentID != note.ID || s.Anchor.Quote != body || s.Anchor.Fingerprint != studyHash(body) {
				t.Fatalf("stale evidence: %+v", s.Anchor)
			}
		}
		memory, err := l.CanvasMemory(ctx, "lec:one", nil, "", nil)
		if err != nil || memory.SourceExcerpts["first"] != body || memory.SourceExcerpts["second"] != body {
			t.Fatalf("stale memory excerpt: %+v %v", memory, err)
		}
		hits, err := l.UnifiedSearch(ctx, body, "lec:one", "", 50)
		if err != nil {
			t.Fatal(err)
		}
		cards := 0
		for _, h := range hits {
			if h.CanvasID == "lec:one" && h.CardID != "" {
				cards++
			}
		}
		if cards != 2 {
			t.Fatalf("expected two card hits for %q: %+v", body, hits)
		}
	}
	check(note.Body)
	note.Body = "secondparagraph"
	if _, err = l.SaveNote(ctx, note); err != nil {
		t.Fatal(err)
	}
	check(note.Body)

	dst, err := l.CreateNotebook(ctx, "Independent", "")
	if err != nil {
		t.Fatal(err)
	}
	fork, err := l.ForkCard(ctx, "nb:"+dst.ID, ForkRequest{SourceCanvasID: "lec:one", SourceCardID: "first"})
	if err != nil {
		t.Fatal(err)
	}
	if fork.Card.NoteID != "" || fork.Card.Text != note.Body {
		t.Fatalf("fork: %+v", fork.Card)
	}
	previous, replacement := note.Body, "\nsource changed"
	edit := &CanvasNoteEdit{NoteID: note.ID, BaseBody: &previous, Body: &replacement}
	// A second device may rename the note while the canvas editor is open.
	note.Title = "Renamed in the library"
	renamed, err := l.SaveNote(ctx, note)
	if err != nil {
		t.Fatal(err)
	}
	saved, err := l.CanvasCardNote(ctx, "lec:one", "first", edit)
	if err != nil || saved.Title != renamed.Title || saved.Path != renamed.Path || saved.Body != replacement {
		t.Fatalf("canvas edit lost concurrent rename: %+v, %v", saved, err)
	}
	if _, err = l.CanvasCardNote(ctx, "lec:one", "second", edit); !errors.Is(err, ErrStudyConflict) {
		t.Fatalf("stale edit: %v", err)
	}
	edit.BaseBody, edit.NoteID = &replacement, "different-note"
	if _, err = l.CanvasCardNote(ctx, "lec:one", "second", edit); !errors.Is(err, ErrStudyConflict) {
		t.Fatalf("changed reference: %v", err)
	}
	empty := ""
	edit.Body, edit.NoteID = &empty, note.ID
	if _, err = l.CanvasCardNote(ctx, "lec:one", "second", edit); err != nil {
		t.Fatal(err)
	}
	if err = l.DeleteNote(ctx, note.ID); err != nil {
		t.Fatal(err)
	}
	if _, err = l.CanvasCardNote(ctx, "lec:one", "first", nil); !errors.Is(err, sql.ErrNoRows) {
		t.Fatalf("deleted note: %v", err)
	}
	hits, err := l.UnifiedSearch(ctx, previous, "lec:one", "", 50)
	if err != nil {
		t.Fatal(err)
	}
	for _, h := range hits {
		if h.CanvasID == "lec:one" && h.CardID != "" {
			t.Fatalf("deleted card body in index: %+v", h)
		}
	}
	copy, err := l.CanvasDocument(ctx, "nb:"+dst.ID, nil)
	if err != nil || copy.Objects[cardIndex(copy, fork.Card.ID)].Text != previous {
		t.Fatalf("changed fork: %+v %v", copy, err)
	}
}

func TestExternalCardRejectsForeignNoteAcrossProjections(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	if err := l.Store.UpsertLectures(ctx, []store.Lecture{{ID: "two", CourseID: "os", Title: "Second"}}); err != nil {
		t.Fatal(err)
	}
	n, err := l.SaveNote(ctx, store.Note{LectureID: "two", Title: "Private", Body: "privateparagraph"})
	if err != nil {
		t.Fatal(err)
	}
	doc, err := l.CanvasDocument(ctx, "lec:one", nil)
	if err != nil {
		t.Fatal(err)
	}
	doc.Objects = append(doc.Objects, StudyObject{ID: "foreign", Type: "markdown", NoteID: n.ID, W: 300, H: 200, Layer: "main"})
	doc, err = l.CanvasDocument(ctx, "lec:one", &doc)
	if err != nil {
		t.Fatal(err)
	}
	if _, err = l.CanvasCardNote(ctx, "lec:one", "foreign", nil); !errors.Is(err, sql.ErrNoRows) {
		t.Fatalf("foreign note returned: %v", err)
	}
	if _, err = l.CanvasContext(ctx, "lec:one", StudyContextRequest{Revision: doc.Revision, Objects: []string{"foreign"}}); !errors.Is(err, sql.ErrNoRows) {
		t.Fatalf("foreign evidence: %v", err)
	}
	m, err := l.CanvasMemory(ctx, "lec:one", nil, "", nil)
	if err != nil || len(m.SourceExcerpts) != 0 {
		t.Fatal(m, err)
	}
	hits, err := l.UnifiedSearch(ctx, n.Body, "lec:one", "", 50)
	if err != nil {
		t.Fatal(err)
	}
	for _, hit := range hits {
		if hit.CanvasID == "lec:one" && hit.CardID == "foreign" {
			t.Fatal(hit)
		}
	}
	target, _ := memoryCanvas(t, l, "Foreign fork destination", nil)
	if _, err = l.ForkCard(ctx, target, ForkRequest{SourceCanvasID: "lec:one", SourceCardID: "foreign"}); !errors.Is(err, sql.ErrNoRows) {
		t.Fatalf("foreign fork: %v", err)
	}
}

func TestChangingMountedPacksRefreshesIndexedNoteText(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	id, doc := memoryCanvas(t, l, "workspace", []string{"os"})
	note, err := l.SaveNote(ctx, store.Note{LectureID: "one", Title: "Material", Body: "mountedbody"})
	if err != nil {
		t.Fatal(err)
	}
	doc.Objects[0].Text = ""
	doc.Objects[0].NoteID = note.ID
	if _, err := l.CanvasDocument(ctx, id, &doc); err != nil {
		t.Fatal(err)
	}
	check := func(want bool) {
		t.Helper()
		hits, err := l.UnifiedSearch(ctx, note.Body, id, "", 20)
		if err != nil {
			t.Fatal(err)
		}
		found := false
		for _, hit := range hits {
			if hit.CanvasID == id && hit.CardID == "a" {
				found = true
			}
		}
		if found != want {
			t.Fatalf("card indexed = %v, want %v, hits: %+v", found, want, hits)
		}
	}
	check(true)
	for _, packs := range [][]string{{}, {"os"}} {
		if _, err := l.PatchCanvas(ctx, id, CanvasPatch{PackIDs: &packs}); err != nil {
			t.Fatal(err)
		}
		check(len(packs) > 0)
	}
}

func TestCourseCanvasCannotUseAnUnownedLessonReference(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	note, err := l.SaveNote(ctx, store.Note{ID: "lesson-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", Title: "Detached", Body: "detached lesson"})
	if err != nil {
		t.Fatal(err)
	}
	doc, err := l.CanvasDocument(ctx, "lec:one", nil)
	if err != nil {
		t.Fatal(err)
	}
	doc.Objects = append(doc.Objects, StudyObject{ID: "reference", Type: "markdown", Layer: "main", W: 240, H: 160, NoteID: note.ID})
	if _, err = l.CanvasDocument(ctx, "lec:one", &doc); err != nil {
		t.Fatal(err)
	}
	next := "unexpected"
	for _, edit := range []*CanvasNoteEdit{nil, {NoteID: note.ID, BaseBody: &note.Body, Body: &next}} {
		if _, err = l.CanvasCardNote(ctx, "lec:one", "reference", edit); !errors.Is(err, sql.ErrNoRows) {
			t.Fatalf("a detached lesson was accessible: %v", err)
		}
	}
}
