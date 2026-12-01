package library

import (
	"bytes"
	"context"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestLegacyDraftReadReviewAndIsolation(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	canvas, original := memoryCanvas(t, l, "Legacy inbox", nil)
	dir := filepath.Join(l.Root, "notebooks", canvas[3:], "study-drafts")
	if err := os.MkdirAll(dir, 0700); err != nil {
		t.Fatal(err)
	}
	write := func(id, data string) string {
		t.Helper()
		file := filepath.Join(dir, id+".json")
		if err := os.WriteFile(file, []byte(data), 0600); err != nil {
			t.Fatal(err)
		}
		return file
	}
	id := strings.Repeat("a", 32)
	legacy := `{"schemaVersion":1,"origin":"external","id":"` + id + `","base":"` + original.BaseHash + `","title":"Draft","operations":[{"op":"add","id":"external-card","x":50,"y":-82,"layer":"main","title":"Question","text":"First paragraph"},{"op":"add","id":"declined","x":91,"y":72,"layer":"main","title":"Aside","text":"Optional"}]}`
	file := write(id, legacy)
	bad := strings.Repeat("b", 32)
	damage := write(bad, "{")
	oversize := write(strings.Repeat("c", 32), strings.Repeat(" ", (128<<10)+1))
	for _, check := range []string{"status", "canvas_id", "evidence"} {
		foreign := studyID()
		write(foreign, strings.Replace(strings.Replace(legacy, id, foreign, 1), `"origin":`, `"`+check+`":"forged","origin":`, 1))
	}
	duplicate := studyID()
	write(duplicate, strings.Replace(strings.Replace(legacy, id, duplicate, 1), `"id":"declined"`, `"id":"external-card"`, 1))
	catalog, err := l.ListCanvases(ctx, "", "", 100)
	if err != nil || len(catalog) != 1 || catalog[0].PendingDrafts != 1 {
		t.Fatalf("catalog: %+v %v", catalog, err)
	}
	pending, err := l.ListDrafts(ctx, canvas)
	if err != nil || len(pending) != 1 || pending[0].ID != id || pending[0].BaseHash != original.BaseHash || len(pending[0].Operations) != 2 {
		t.Fatal(pending, err)
	}
	op := pending[0].Operations[0]
	if op.Status != "pending" || op.Card == nil || op.Card.Text != "First paragraph" || op.Card.Y != -82 || len(op.EvidenceIDs) != 0 {
		t.Fatalf("operation: %+v", op)
	}
	if b, err := os.ReadFile(file); err != nil || string(b) != legacy {
		t.Fatal("read rewrote legacy file", err)
	}
	if _, err := l.ApplyDraft(ctx, canvas, bad, nil); err == nil {
		t.Fatal("accepted malformed draft")
	}
	d, err := l.CanvasDocument(ctx, canvas, nil)
	if err != nil || d.BaseHash != original.BaseHash {
		t.Fatal("review changed document", err)
	}
	for _, path := range []string{damage, oversize} {
		if err := os.Remove(path); err != nil {
			t.Fatal(err)
		}
	}
	if _, err = l.RejectDraft(ctx, canvas, id, []string{"declined"}); err != nil {
		t.Fatal(err)
	}
	accept, err := l.ApplyDraft(ctx, canvas, id, nil)
	if err != nil || accept.Commit == nil {
		t.Fatal(accept, err)
	}
	again, err := l.ApplyDraft(ctx, canvas, id, nil)
	if err != nil || again.Commit == nil || again.Commit.ID != accept.Commit.ID {
		t.Fatal(again, err)
	}
	pending, err = l.ListDrafts(ctx, canvas)
	if err != nil || len(pending) != 0 {
		t.Fatal(pending, err)
	}
	d, err = l.CanvasDocument(ctx, canvas, nil)
	if err != nil || cardIndex(d, "external-card") < 0 || cardIndex(d, "declined") >= 0 {
		t.Fatal("approval not respected", err)
	}
	if _, err = l.RevertCommit(ctx, canvas, accept.Commit.ID); err != nil {
		t.Fatal(err)
	}
	// A conflicting second operation cannot publish the first.
	collision := strings.ReplaceAll(legacy, id, bad)
	collision = strings.Replace(collision, `"id":"declined"`, `"id":"a"`, 1)
	write(bad, collision)
	before, _ := l.CanvasDocument(ctx, canvas, nil)
	if _, err = l.ApplyDraft(ctx, canvas, bad, nil); !errors.Is(err, ErrStudyConflict) {
		t.Fatal(err)
	}
	after, err := l.CanvasDocument(ctx, canvas, nil)
	if err != nil || before.BaseHash != after.BaseHash {
		t.Fatal("partial conflicting draft", err)
	}
}

func TestLegacyDraftOfflineBundle(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	id, doc := memoryCanvas(t, l, "Portable", nil)
	draft := studyID()
	dir := filepath.Join(l.Root, "notebooks", id[3:], "study-drafts")
	if err := os.MkdirAll(dir, 0700); err != nil {
		t.Fatal(err)
	}
	data := `{"id":"` + draft + `","schemaVersion":1,"origin":"external","base":"` + doc.BaseHash + `","title":"Portable","operations":[{"op":"add","id":"portable","x":11,"y":12,"layer":"main","title":"title","text":"paragraph"}]}`
	if err := os.WriteFile(filepath.Join(dir, draft+".json"), []byte(data), 0600); err != nil {
		t.Fatal(err)
	}
	var buf bytes.Buffer
	if err := l.ExportCanvasBundle(ctx, id, false, &buf); err != nil {
		t.Fatal(err)
	}
	other, _ := reviewFixture(t)
	imported, err := other.ImportCanvasBundle(ctx, bytes.NewReader(buf.Bytes()), int64(buf.Len()))
	if err != nil || imported.PendingDrafts != 1 {
		t.Fatal(imported, err)
	}
	result, err := other.ApplyDraft(ctx, imported.ID, draft, nil)
	if err != nil || result.Commit == nil {
		t.Fatal(result, err)
	}
}

func TestDamagedNotebookMetadataLeavesHealthyRecordsAvailable(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	good, _ := memoryCanvas(t, l, "Healthy", nil)
	bad, _ := memoryCanvas(t, l, "Damaged", nil)
	path := filepath.Join(l.Root, "notebooks", bad[3:], "notebook.json")
	if err := os.WriteFile(path, []byte("{"), 0600); err != nil {
		t.Fatal(err)
	}
	list, err := l.ListCanvases(ctx, "", "", 50)
	if err != nil || len(list) != 1 || list[0].ID != good {
		t.Fatal(list, err)
	}
	if _, err = l.CanvasDocument(ctx, bad, nil); err == nil {
		t.Fatal("corrupt metadata opened")
	}
}
