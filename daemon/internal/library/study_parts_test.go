package library

import (
	"context"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"reflect"
	"testing"
)

// Build a content-addressed history in a temporary library using only synthetic data.
func TestSplitNotebookRoundTrip(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	n, err := l.CreateNotebook(ctx, "Archive", "")
	if err != nil {
		t.Fatal(err)
	}
	dir := filepath.Join(l.Root, "notebooks", n.ID)
	main := filepath.Join(dir, "study-canvas.json")
	if err := os.Remove(main); err != nil {
		t.Fatal(err)
	}
	put := func(key, ext, content string) string {
		t.Helper()
		hash := studyHash(content)
		base := filepath.Join(dir, "study-parts", key)
		if err := os.MkdirAll(base, 0700); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(filepath.Join(base, hash+ext), []byte(content), 0600); err != nil {
			t.Fatal(err)
		}
		return hash
	}
	part := func(key string, value any) string {
		t.Helper()
		data, err := json.Marshal(value)
		if err != nil {
			t.Fatal(err)
		}
		return put(key, ".json", string(data))
	}
	card := StudyObject{ID: "sample", Type: "markdown", Title: "Archive", Layer: "main", W: 200, H: 120}
	key := "cards/" + studyHash(card.ID)
	body := put("bodies/"+studyHash(card.ID), ".md", "Recovered paragraphs.")
	stroke := StudyStroke{ID: "pen", Layer: "main", Anchor: card.ID, Tool: "pen", Width: 3, Color: 0xff333333, Points: [][3]float64{{10.25, 30, .16}, {32, 44, .81}}}
	ink := "ink/" + studyHash("ink group")
	board := map[string]any{"schemaVersion": 1, "version": 3, "revision": 17, "layers": []StudyLayer{{ID: "main", Name: "Notes", Visible: true}}, "objects": []any{}, "strokes": []any{}}
	parts := map[string]string{"board/state": part("board/state", board), key: part(key, map[string]any{"schemaVersion": 1, "value": card, "body": body}), ink: part(ink, []StudyStroke{stroke}), "orders/cards": part("orders/cards", []string{card.ID}), "orders/ink": part("orders/ink", map[string]any{"schemaVersion": 1, "ids": []string{stroke.ID}})}
	decision := "decisions/" + studyHash("review")
	parts[decision] = part(decision, map[string]any{"schemaVersion": 1, "value": map[string]string{"id": "review", "state": "accepted"}})
	parts["orders/decisions"] = part("orders/decisions", []string{"review"})
	base := part("changes", map[string]any{"version": 1, "parents": []string{}, "parts": parts})
	board["revision"] = 18
	part("changes", map[string]any{"schemaVersion": 1, "parents": []string{base}, "parts": map[string]string{"board/state": part("board/state", board)}})
	list, err := l.ListCanvases(ctx, "", "", 0)
	if err != nil || len(list) != 1 || list[0].CardCount != 1 {
		t.Fatalf("summary: %+v %v", list, err)
	}
	doc, err := l.NotebookCanvas(ctx, n.ID, nil)
	if err != nil || doc.Revision != 18 || doc.BaseHash == "" || len(doc.Objects) != 1 || doc.Objects[0].Text != "Recovered paragraphs." || !reflect.DeepEqual(doc.Strokes, []StudyStroke{stroke}) {
		t.Fatalf("recovered: %+v %v", doc, err)
	}
	if _, err = os.Stat(main); !errors.Is(err, os.ErrNotExist) {
		t.Fatalf("read wrote the document: %v", err)
	}
	originalBody := filepath.Join(dir, "study-parts", "bodies", studyHash(card.ID), body+".md")
	if err = os.WriteFile(originalBody, []byte("corrupted"), 0600); err != nil {
		t.Fatal(err)
	}
	if _, err = l.NotebookCanvas(ctx, n.ID, &doc); !errors.Is(err, ErrStudyInvalid) {
		t.Fatalf("damaged blob accepted: %v", err)
	}
	if _, err = os.Stat(main); !errors.Is(err, os.ErrNotExist) {
		t.Fatalf("published damaged history: %v", err)
	}
	if err = os.WriteFile(originalBody, []byte("Recovered paragraphs."), 0600); err != nil {
		t.Fatal(err)
	}
	stale := doc
	doc.Objects[0].Title = "Edited"
	doc.Version = 9
	if _, err = l.CanvasDocument(ctx, "nb:"+n.ID, &doc); err != nil {
		t.Fatal(err)
	}
	if _, err = l.NotebookCanvas(ctx, n.ID, &stale); !errors.Is(err, ErrStudyConflict) {
		t.Fatalf("stale save: %v", err)
	}
	data, err := os.ReadFile(main)
	if err != nil {
		t.Fatal(err)
	}
	var disk struct {
		Decisions []struct{ ID, State string } `json:"desk_decisions"`
	}
	if err = json.Unmarshal(data, &disk); err != nil || len(disk.Decisions) != 1 || disk.Decisions[0].State != "accepted" {
		t.Fatalf("lost stored decision: %s %v", data, err)
	}
	again, err := l.NotebookCanvas(ctx, n.ID, nil)
	if err != nil || again.Revision != 19 || again.Objects[0].Title != "Edited" || again.Objects[0].Text != "Recovered paragraphs." || !reflect.DeepEqual(again.Strokes, []StudyStroke{stroke}) {
		t.Fatalf("round trip: %+v %v", again, err)
	}
}

func TestSplitMergeUsesNewestAssignmentOrReportsConflict(t *testing.T) {
	change := func(value string, parents ...string) studyPartChange {
		c := studyPartChange{Parents: parents}
		if value != "unchanged" {
			c.Parts = map[string]string{"k": value}
		}
		return c
	}
	r := studyPartReader{walkLeft: 100, changes: map[string]studyPartChange{
		"root": change("original"), "left": change("updated", "root"), "right": change("unchanged", "root"), "merge": change("unchanged", "left", "right"),
	}}
	v, err := r.valueAt("merge", "k")
	if err != nil || v != "updated" {
		t.Fatalf("inherited ancestor overrode edit: %q %v", v, err)
	}
	r.changes["right"] = change("different", "root")
	if _, err = r.valueAt("merge", "k"); !errors.Is(err, ErrStudyConflict) {
		t.Fatalf("chose between independent edits: %v", err)
	}
	r.changes["merge"] = change("", "left", "right")
	if v, err = r.valueAt("merge", "k"); err != nil || v != "" {
		t.Fatalf("explicit deletion was lost: %q %v", v, err)
	}
}

func TestCatalogOnlyNotebookIsBlankButDamagedArchiveIsNot(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	n, err := l.CreateNotebook(ctx, "未命名画布", "")
	if err != nil {
		t.Fatal(err)
	}
	dir := filepath.Join(l.Root, "notebooks", n.ID)
	if err = os.Remove(filepath.Join(dir, "study-canvas.json")); err != nil {
		t.Fatal(err)
	}
	d, err := l.CanvasDocument(ctx, "nb:"+n.ID, nil)
	if err != nil || len(d.Objects) != 0 || len(d.Layers) != 1 || d.Camera.Z != 1 {
		t.Fatalf("blank notebook: %+v %v", d, err)
	}
	if err = os.Mkdir(filepath.Join(dir, "study-parts"), 0700); err != nil {
		t.Fatal(err)
	}
	if _, err = l.NotebookCanvas(ctx, n.ID, &d); err == nil {
		t.Fatal("saved over incomplete parts")
	}
	if err = l.DiscardEmptyCanvas(ctx, n.ID); err == nil {
		t.Fatal("discarded incomplete history")
	}
	if _, err = os.Stat(filepath.Join(dir, "notebook.json")); err != nil {
		t.Fatal(err)
	}
}
