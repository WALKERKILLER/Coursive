package library

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"reflect"
	"testing"
)

func TestCanvasDraftsAndTraceLeaveDocumentUntouched(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	id, doc := memoryCanvas(t, l, "draft inbox", nil)
	dir := filepath.Join(l.Root, "notebooks", id[3:])
	original, err := os.ReadFile(filepath.Join(dir, "study-canvas.json"))
	if err != nil {
		t.Fatal(err)
	}
	draft := CanvasDraft{BaseRevision: doc.Revision, Title: "Sketch", Author: DraftAuthor{Kind: "builtin", ID: "c", Label: "C"}}
	for _, name := range []string{"sketch-a", "sketch-b"} {
		draft.Operations = append(draft.Operations, DraftOperation{ID: name, Kind: "add", Card: &StudyObject{ID: name, Layer: "main", Type: "markdown", Title: name, W: 300, H: 200}})
	}
	draft, err = l.CreateDraft(ctx, id, draft)
	if err != nil {
		t.Fatal(err)
	}
	pending, err := l.ListDrafts(ctx, id)
	if err != nil || len(pending) != 1 {
		t.Fatal(pending, err)
	}
	if _, err = l.CheckCanvasTrace(ctx, id, CanvasTrace{Tool: "source_slice", State: "reading", Author: "C", ObjectID: "a"}); err != nil {
		t.Fatal(err)
	}
	if _, err = l.CheckCanvasTrace(ctx, id, CanvasTrace{Tool: "source_slice", State: "done", Author: "C", ObjectID: "unknown"}); err == nil {
		t.Fatal("accepted missing card")
	}
	if _, err = l.RejectDraft(ctx, id, draft.ID, []string{"missing"}); err == nil {
		t.Fatal("unknown op")
	}
	one, err := l.RejectDraft(ctx, id, draft.ID, []string{"sketch-a"})
	if err != nil || one.Operations[0].Status != "rejected" || one.Operations[1].Status != "pending" {
		t.Fatal(one, err)
	}
	if _, err = l.RejectDraft(ctx, id, draft.ID, nil); err != nil {
		t.Fatal(err)
	}
	if pending, err = l.ListDrafts(ctx, id); err != nil || len(pending) != 0 {
		t.Fatal(pending, err)
	}
	got, err := os.ReadFile(filepath.Join(dir, "study-canvas.json"))
	if err != nil || !reflect.DeepEqual(original, got) {
		t.Fatal("proposal or rejection changed document", err)
	}
	if err = os.Rename(filepath.Join(dir, "study-drafts"), filepath.Join(dir, "other")); err != nil {
		t.Fatal(err)
	}
	if err = os.Symlink("other", filepath.Join(dir, "study-drafts")); err != nil {
		t.Fatal(err)
	}
	if _, err = l.ListDrafts(ctx, id); err == nil {
		t.Fatal("followed a linked draft directory")
	}
}

func TestApplyPartialDraftAndRevertRealFlutterInk(t *testing.T) {
	raw, err := os.ReadFile("testdata/flutter-rotated-ink.json")
	if err != nil {
		t.Fatal(err)
	}
	var fixtures []struct {
		Rotation float64     `json:"rotation"`
		Stroke   StudyStroke `json:"stroke"`
	}
	if err = json.Unmarshal(raw, &fixtures); err != nil || len(fixtures) != 2 {
		t.Fatal(err)
	}
	for _, fixture := range fixtures {
		l, _ := reviewFixture(t)
		ctx := context.Background()
		id, doc := memoryCanvas(t, l, "rotate", nil)
		blank := StudyStroke{ID: "free", Layer: "main", Tool: "pen", Color: 0xff121212, Width: 2.5, Points: [][3]float64{{9, 11, .25}, {-15, 6, .625}}}
		ops := []DraftOperation{
			{ID: "one", Kind: "add", Card: &StudyObject{ID: "ai", Type: "markdown", Layer: "main", X: 100, Y: 60, W: 320, H: 180}},
			{ID: "two", Kind: "add", Card: &StudyObject{ID: "other", Type: "markdown", Layer: "main", W: 320, H: 180}},
			{ID: "edge", Kind: "connect", Connection: &StudyConnection{ID: "new-edge", From: "a", To: "ai"}},
			{ID: "later-edge", Kind: "connect", Connection: &StudyConnection{ID: "later", From: "other", To: "ai"}},
		}
		draft, err := l.CreateDraft(ctx, id, CanvasDraft{BaseRevision: doc.Revision, Title: "Review", Author: DraftAuthor{ID: "c", Kind: "builtin", Label: "C"}, Operations: ops})
		if err != nil {
			t.Fatal(err)
		}
		result, err := l.ApplyDraft(ctx, id, draft.ID, []string{"one", "edge", "later-edge"})
		if err != nil {
			t.Fatal(err)
		}
		if result.Draft.Status != "partially_applied" || result.Draft.Operations[3].Status != "pending" {
			t.Fatal(result)
		}
		same, err := l.ApplyDraft(ctx, id, draft.ID, []string{"one", "edge"})
		if err != nil || same.Revision != result.Revision || same.Commit.ID != result.Commit.ID {
			t.Fatal(same, err)
		}
		rest, err := l.ApplyDraft(ctx, id, draft.ID, nil)
		if err != nil || rest.Draft.Status != "applied" {
			t.Fatal(rest, err)
		}
		doc, err = l.CanvasDocument(ctx, id, nil)
		if err != nil {
			t.Fatal(err)
		}
		doc.Objects[cardIndex(doc, "ai")].Rotation = fixture.Rotation
		doc.Version = 9
		doc.Strokes = append(doc.Strokes, blank, fixture.Stroke)
		doc, err = l.CanvasDocument(ctx, id, &doc)
		if err != nil {
			t.Fatal(err)
		}
		original, err := json.Marshal(doc.Strokes[0])
		if err != nil {
			t.Fatal(err)
		}
		before, err := json.Marshal(doc.Strokes[1].Points)
		if err != nil {
			t.Fatal(err)
		}
		reverted, err := l.RevertCommit(ctx, id, result.Commit.ID)
		if err != nil {
			t.Fatal(err)
		}
		doc, err = l.CanvasDocument(ctx, id, nil)
		if err != nil {
			t.Fatal(err)
		}
		if len(doc.Strokes) != 2 || cardIndex(doc, "ai") >= 0 || cardIndex(doc, "other") < 0 || len(doc.Connections) != 1 {
			t.Fatal(doc)
		}
		untouched, _ := json.Marshal(doc.Strokes[0])
		after, _ := json.Marshal(doc.Strokes[1].Points)
		expected := fixture.Stroke
		expected.Anchor = ""
		expected.Page = 0
		if !bytes.Equal(original, untouched) || !bytes.Equal(before, after) || !reflect.DeepEqual(expected, doc.Strokes[1]) {
			t.Fatal("stroke drift", doc.Strokes)
		}
		again, err := l.RevertCommit(ctx, id, result.Commit.ID)
		if err != nil || again.Revision != reverted.Revision {
			t.Fatal(again, err)
		}
	}
}

func TestRecoverAcceptedDraftAfterDocumentRename(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	id, doc := memoryCanvas(t, l, "recovery", nil)
	draft, err := l.CreateDraft(ctx, id, CanvasDraft{BaseRevision: doc.Revision, Title: "move", Author: DraftAuthor{Kind: "plugin", ID: "example", Label: "Plugin"}, Operations: []DraftOperation{{ID: "one", Kind: "move", Card: &StudyObject{ID: "a", X: 40, Y: 32}}}})
	if err != nil {
		t.Fatal(err)
	}
	committed, err := l.ApplyDraft(ctx, id, draft.ID, nil)
	if err != nil {
		t.Fatal(err)
	}
	current, err := l.CanvasDocument(ctx, id, nil)
	if err != nil {
		t.Fatal(err)
	}
	h, err := l.resolveCanvas(ctx, id)
	if err != nil {
		t.Fatal(err)
	}
	defer h.Root.Close()
	tx := canvasTransaction{Before: doc.BaseHash, After: current.BaseHash, Commit: *committed.Commit, Draft: committed.Draft}
	raw, _ := json.Marshal(tx)
	for _, first := range []string{"list", "patch", "document", "drafts", "memory", "history"} {
		t.Run(first, func(t *testing.T) {
			if err := writeStudyBytes(h.Root, h.Dir+"/"+canvasWAL, raw); err != nil {
				t.Fatal(err)
			}
			if err := h.Root.Remove(h.Dir + "/study-commits/" + tx.Commit.ID + ".json"); err != nil {
				t.Fatal(err)
			}
			if err := writeDraft(h, draft); err != nil {
				t.Fatal(err)
			}
			switch first {
			case "list":
				list, err := l.ListCanvases(ctx, "", "recovery", 0)
				if err != nil || len(list) != 1 || list[0].PendingDrafts != 0 {
					t.Errorf("list after restart: %+v, %v", list, err)
				}
			case "patch":
				pinned := true
				summary, err := l.PatchCanvas(ctx, id, CanvasPatch{Pinned: &pinned})
				if err != nil || !summary.Pinned || summary.PendingDrafts != 0 {
					t.Errorf("patch after restart: %+v, %v", summary, err)
				}
			case "document":
				if _, err := l.CanvasDocument(ctx, id, nil); err != nil {
					t.Fatal(err)
				}
			case "drafts":
				if pending, err := l.ListDrafts(ctx, id); err != nil || len(pending) != 0 {
					t.Fatal(pending, err)
				}
			case "memory":
				if _, err := l.CanvasMemory(ctx, id, nil, "", nil); err != nil {
					t.Fatal(err)
				}
			case "history":
				if _, err := l.ListCommits(ctx, id); err != nil {
					t.Fatal(err)
				}
			}
			if _, err := h.Root.Lstat(h.Dir + "/" + canvasWAL); !errors.Is(err, os.ErrNotExist) {
				t.Errorf("journal after first access: %v", err)
			}
			history, err := l.ListCommits(ctx, id)
			if err != nil || len(history) != 1 || history[0].ID != tx.Commit.ID {
				t.Fatal(history, err)
			}
		})
	}
	current.Strokes = []StudyStroke{{ID: "pen", Layer: "main", Anchor: "a", Tool: "pen", Color: 10, Width: 1, Points: [][3]float64{{49, 39, .5}}}}
	current, err = l.CanvasDocument(ctx, id, &current)
	if err != nil {
		t.Fatal(err)
	}
	if _, err = l.RevertCommit(ctx, id, tx.Commit.ID); err != nil {
		t.Fatal(err)
	}
	got, err := l.CanvasDocument(ctx, id, nil)
	if err != nil || !reflect.DeepEqual(got.Strokes, current.Strokes) {
		t.Fatal(got.Strokes, err)
	}
}
