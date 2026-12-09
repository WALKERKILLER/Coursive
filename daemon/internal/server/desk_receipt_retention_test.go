package server

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func TestDeskReceiptHistoryAndGroupedUndoSkipUnreadableFiles(t *testing.T) {
	f := newAppFixture(t)
	f.policy("full")
	writer := f.grant()["key"].(string)
	create := func(title string) map[string]any {
		return f.tool(writer, "create_course", map[string]any{"title": title, "task_id": "lessons", "request_id": title}, 200).(map[string]any)
	}
	first, second := create("First"), create("Second")
	root, err := f.server.receiptRoot()
	if err != nil {
		t.Fatal(err)
	}
	defer root.Close()
	damaged := fmt.Sprintf("receipt-%048x.json", 1)
	if err = root.WriteFile(damaged, []byte("{"), 0600); err != nil {
		t.Fatal(err)
	}
	f.restartBridge()
	reader := f.grant()["key"].(string)
	history := f.call("GET", "/api/desk-bridge/receipts?diagnostics=1", f.server.Token, nil, 200).(map[string]any)
	if len(history["receipts"].([]any)) != 2 || history["unreadable_count"] != float64(1) {
		t.Fatal(history)
	}
	if len(f.call("GET", "/api/desk-bridge/receipts", f.server.Token, nil, 200).([]any)) != 2 {
		t.Fatal("compatibility history omitted healthy receipts")
	}
	result := f.tool(reader, "undo_action", map[string]any{"receipt_id": first["receipt_id"]}, 200).(map[string]any)
	if result["unreadable_count"] != float64(1) || len(result["retained"].([]any)) != 0 {
		t.Fatal(result)
	}
	for _, action := range []map[string]any{first, second} {
		rec, err := f.server.readReceipt(action["receipt_id"].(string))
		if err != nil || !rec.Undone {
			t.Fatal("group undo missed healthy receipt", err)
		}
	}
}

func TestDeskReceiptRetentionPrunesWholeTasksAndReservesSpace(t *testing.T) {
	f := newAppFixture(t)
	now := time.Now()
	add := func(i int, group string, age time.Duration) string {
		t.Helper()
		id := fmt.Sprintf("receipt-%048x", i)
		rec := deskReceipt{ID: id, Group: group, Name: "create_course", Created: now.Add(-age).UnixNano(), Result: map[string]any{"state": "accepted"}}
		if err := f.server.saveReceipt(rec); err != nil {
			t.Fatal(err)
		}
		path := filepath.Join(filepath.Dir(f.server.DeskPairFile), "desk-receipts", id+".json")
		if err := os.Chtimes(path, now.Add(-age), now.Add(-age)); err != nil {
			t.Fatal(err)
		}
		return id
	}
	exists := func(id string) bool {
		t.Helper()
		_, err := f.server.readReceipt(id)
		if err != nil && !errors.Is(err, os.ErrNotExist) {
			t.Fatal(err)
		}
		return err == nil
	}
	a := add(1, "shared", 40*24*time.Hour)
	b := add(2, "shared", 48*time.Hour)
	stale := add(3, "", 31*24*time.Hour)
	c := add(4, "active", time.Hour)
	next := fmt.Sprintf("receipt-%048x", 5)
	if err := f.server.maintainDeskReceipts(t.Context(), now, "", "", 3); err != nil {
		t.Fatal(err)
	}
	if exists(stale) || !exists(a) || !exists(b) {
		t.Fatal("age policy split or retained the wrong task")
	}
	if err := f.server.maintainDeskReceipts(t.Context(), now, next, "active", 3); err != nil {
		t.Fatal(err)
	}
	if exists(a) || exists(b) || !exists(c) {
		t.Fatal("count policy split or retained the wrong task")
	}

	// Recover the remainder of a retired task after an interrupted prune,
	// even when the surviving files no longer reach the count limit.
	orphan := add(6, "interrupted", time.Hour)
	root, err := f.server.receiptRoot()
	if err != nil {
		t.Fatal(err)
	}
	defer root.Close()
	if err := root.WriteFile(retirementFile("interrupted"), nil, 0600); err != nil {
		t.Fatal(err)
	}
	if exists(orphan) {
		t.Fatal("partially retired task visible to undo")
	}
	if err := f.server.maintainDeskReceipts(t.Context(), now, "", "", 3); err != nil {
		t.Fatal(err)
	}
	if _, err := root.Lstat(orphan + ".json"); !errors.Is(err, os.ErrNotExist) {
		t.Fatal("interrupted retirement not completed", err)
	}

	f.server.bridge.actions[c[len("receipt-"):]] = &appAction{State: "pending"}
	err = f.server.maintainDeskReceipts(t.Context(), now, next, "", 1)
	var api apiError
	if !errors.As(err, &api) || api.Code != 429 || !exists(c) {
		t.Fatalf("pending task lost or no admission limit: %v", err)
	}
}

func TestDeskReceiptRetentionProtectsStagedDraftAfterRestart(t *testing.T) {
	f := newAppFixture(t)
	f.policy("full")
	key := f.grant()["key"].(string)
	canvas := f.tool(key, "create_canvas", map[string]any{"title": "Drafts", "open_in_app": false}, 200).(map[string]any)["receipt"].(map[string]any)["canvas_id"].(string)
	view := f.tool(key, "get_canvas", map[string]any{"canvas_id": canvas}, 200).(map[string]any)
	proposal := f.tool(key, "propose", map[string]any{"canvas_id": canvas, "base": view["base"], "title": "Draft", "stage_only": true, "request_id": "pending", "operations": []map[string]any{{"op": "add", "id": "note", "title": "Note", "text": "Line", "x": 0, "y": 0, "layer": "main"}}}, 200).(map[string]any)
	rec, err := f.server.readReceipt(proposal["receipt_id"].(string))
	if err != nil {
		t.Fatal(err)
	}
	var draftDir string
	err = filepath.WalkDir(f.server.Lib.Root, func(path string, d os.DirEntry, err error) error {
		if err == nil && d.Name() == rec.PendingTask+".json" && filepath.Base(filepath.Dir(path)) == "study-drafts" {
			draftDir = filepath.Dir(path)
		}
		return err
	})
	if err != nil || draftDir == "" {
		t.Fatal("missing staged draft", err)
	}
	if err := os.WriteFile(filepath.Join(draftDir, fmt.Sprintf("%032x.json", 1)), []byte("{"), 0600); err != nil {
		t.Fatal(err)
	}
	f.restartBridge()
	now := time.Now().Add(31 * 24 * time.Hour)
	if err := f.server.maintainDeskReceipts(t.Context(), now, "", "", 1); err != nil {
		t.Fatal(err)
	}
	if _, err := f.server.readReceipt(proposal["receipt_id"].(string)); err != nil {
		t.Fatal("staged draft lost its receipt", err)
	}
}
