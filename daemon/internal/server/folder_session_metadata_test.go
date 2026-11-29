package server

import (
	"bufio"
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/datasync"
)

func TestNodeAndFolderSyncPreserveBothSessionEdits(t *testing.T) {
	node, err := exec.LookPath("node")
	if err != nil {
		t.Skip("cross-runtime regression requires Node")
	}
	exchange := t.TempDir()
	sender, receiver := folderIntegratedServer(t, exchange), folderIntegratedServer(t, exchange)
	putFolderIntegration(t, sender.Lib.Root, "courses/pilot/course.json", `{"id":"pilot","title":"Pilot"}`)
	putFolderIntegration(t, sender.Data.Roots.Data, "agent/sessions-meta.json", `{"imported":{"kind":"course","course_id":"pilot"}}`)
	putFolderIntegration(t, sender.Data.Roots.Data, "agent/sessions/imported.jsonl", "{\"type\":\"session\",\"id\":\"imported\"}\n")
	syncIntegrated(t, sender)
	api := httptest.NewServer(receiver.Handler())
	t.Cleanup(api.Close)

	ctx, cancel := context.WithTimeout(t.Context(), 20*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, node, "--input-type=module", "-e", `
import assert from "node:assert/strict";
import { createInterface } from "node:readline";
import { Bot } from "./src/bot.mjs";

const bot = new Bot(process.argv[1]);
const input = createInterface({input: process.stdin});
const replies = input[Symbol.asyncIterator]();
async function waitForGo(stage) {
  process.stdout.write(stage + "\n");
  assert.equal((await replies.next()).value, "continue");
}

await bot.load();
const refresh = bot.refresh.bind(bot);
function pauseAfterRefresh() {
  bot.refresh = async () => {
    await refresh();
    bot.refresh = refresh;
    await waitForGo("snapshot");
  };
}
pauseAfterRefresh();
await bot.setKind("local", {kind: "course", course_id: "local-course"});
assert.equal(bot.kindOf("imported").course_id, "pilot");

pauseAfterRefresh();
const kind = {kind: "task"};
await assert.rejects(bot.setKind("retry", kind), {status: 500});
await waitForGo("rejected");
await bot.setKind("retry", kind);
assert.deepEqual(bot.kindOf("retry"), kind);
assert.equal(bot.kindOf("imported-later").course_id, "pilot");
input.close();
process.stdin.pause();
`, filepath.Join(receiver.Data.Roots.Data, "agent"))
	cmd.Dir = filepath.Join("..", "..", "..", "agent")
	cmd.Env = append(os.Environ(), "COURSIVE_URL="+api.URL, "COURSIVE_TOKEN="+receiver.Token)
	cmd.Stderr = os.Stderr
	in, err := cmd.StdinPipe()
	if err != nil {
		t.Fatal(err)
	}
	out, err := cmd.StdoutPipe()
	if err != nil {
		t.Fatal(err)
	}
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	defer func() {
		cancel()
		if cmd.ProcessState == nil {
			_ = cmd.Wait()
		}
	}()
	progress := bufio.NewReader(out)
	expect := func(stage string) {
		t.Helper()
		line, err := progress.ReadString('\n')
		if err != nil || line != stage+"\n" {
			t.Fatalf("expect Node stage %s: %q, %v", stage, line, err)
		}
	}
	resume := func() {
		t.Helper()
		if _, err := io.WriteString(in, "continue\n"); err != nil {
			t.Fatal(err)
		}
	}
	expect("snapshot")
	syncIntegrated(t, receiver)
	resume()

	expect("snapshot")
	p := filepath.Join(receiver.Data.Roots.Data, "agent", "sessions-meta.json")
	healthy, err := os.ReadFile(p)
	if err != nil {
		t.Fatal(err)
	}
	putFolderIntegration(t, sender.Data.Roots.Data, "agent/sessions-meta.json", `{"imported":{"kind":"course","course_id":"pilot"},"imported-later":{"kind":"course","course_id":"pilot"}}`)
	const secondLog = "{\"type\":\"session\",\"id\":\"imported-later\"}\n"
	putFolderIntegration(t, sender.Data.Roots.Data, "agent/sessions/imported-later.jsonl", secondLog)
	syncIntegrated(t, sender)
	injectFailure := true
	receiver.Data.Changed = func(ctx context.Context, scope datasync.RefreshScope) datasync.RefreshScope {
		if scope.Assistant && injectFailure {
			injectFailure = false
			putFolderIntegration(t, receiver.Data.Roots.Data, "agent/sessions-meta.json", "null")
		}
		return receiver.DataArrived(ctx, scope)
	}
	result, err := receiver.Data.Sync(ctx)
	if err != nil || !result.Partial {
		t.Fatalf("session projection failure was not reported: %+v, %v", result, err)
	}
	assertIntegrationBytes(t, receiver.Data.Roots.Data, "agent/sessions/imported-later.jsonl", secondLog)
	resume()
	expect("rejected")
	assertIntegrationBytes(t, receiver.Data.Roots.Data, "agent/sessions-meta.json", "null")
	courseCache := "agent/course-sessions/pilot.json"
	cache, err := os.ReadFile(filepath.Join(receiver.Data.Roots.Data, courseCache))
	if err != nil {
		t.Fatal(err)
	}
	result, err = receiver.Data.Sync(ctx)
	if err != nil || !result.Partial || result.Uploaded != 0 || result.Downloaded != 0 || result.Deleted != 0 {
		t.Fatalf("a failed retry should leave the received cache in place: %+v, %v", result, err)
	}
	assertIntegrationBytes(t, receiver.Data.Roots.Data, courseCache, string(cache))
	putFolderIntegration(t, receiver.Data.Roots.Data, "agent/sessions-meta.json", string(healthy))
	result, err = receiver.Data.Sync(ctx)
	if err != nil || result.Partial || result.Downloaded != 0 {
		t.Fatalf("pending session projection should recover without repeated transfer: %+v, %v", result, err)
	}
	projected, err := datasync.ReadFolderSessionMetadata(p)
	if err != nil || projected["imported-later"]["course_id"] != "pilot" {
		t.Fatalf("recovery did not project the previously received session: %v, %v", projected, err)
	}
	resume()
	in.Close()
	if err := cmd.Wait(); err != nil {
		t.Fatal(err)
	}
	meta, err := datasync.ReadFolderSessionMetadata(p)
	if err != nil || meta["imported"]["course_id"] != "pilot" || meta["local"]["course_id"] != "local-course" || meta["retry"]["kind"] != "task" {
		t.Fatalf("both edits and the retried update must survive: %v, %v", meta, err)
	}
}

func TestAgentSessionDeletionValidatesAndWaitsBeforeChangingDisk(t *testing.T) {
	s := folderIntegratedServer(t, t.TempDir())
	root := s.Data.Roots.Data
	const metaPath = "agent/sessions-meta.json"
	const logPath = "agent/sessions/target.jsonl"
	const meta = `{"target":{"kind":"course","course_id":"pilot"},"other":{"kind":"chat","extension":{"value":9007199254740993}}}`
	const wrongLog = "{\"type\":\"session\",\"id\":\"other\"}\n"
	const rightLog = "{\"type\":\"session\",\"id\":\"target\"}\n"
	putFolderIntegration(t, root, metaPath, meta)
	putFolderIntegration(t, root, logPath, wrongLog)
	handler := s.Handler()
	remove := func(log, token string) int {
		r := httptest.NewRequest(http.MethodDelete, "/api/agent/session-metadata/target?log="+url.QueryEscape(log), nil)
		if token != "" {
			r.Header.Set("Authorization", "Bearer "+token)
		}
		w := httptest.NewRecorder()
		handler.ServeHTTP(w, r)
		return w.Code
	}
	if code := remove("target.jsonl", ""); code != http.StatusUnauthorized {
		t.Fatalf("unauthenticated removal: %d", code)
	}
	for _, name := range []string{"../target.jsonl", `C:\target.jsonl`, "target.jsonl"} {
		if code := remove(name, s.Token); code != http.StatusConflict {
			t.Fatalf("unsafe or mismatched log %q: %d", name, code)
		}
	}
	assertIntegrationBytes(t, root, metaPath, meta)
	assertIntegrationBytes(t, root, logPath, wrongLog)

	putFolderIntegration(t, root, logPath, rightLog)
	if err := s.Data.WithLibraryWrite(func() error {
		if code := remove("target.jsonl", s.Token); code != http.StatusConflict {
			t.Fatalf("deletion while a sync owns the gate: %d", code)
		}
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	assertIntegrationBytes(t, root, metaPath, meta)
	assertIntegrationBytes(t, root, logPath, rightLog)

	putFolderIntegration(t, root, metaPath, "null")
	if code := remove("target.jsonl", s.Token); code != http.StatusInternalServerError {
		t.Fatalf("deletion with an unreadable index: %d", code)
	}
	assertIntegrationBytes(t, root, logPath, rightLog)
	putFolderIntegration(t, root, metaPath, meta)
	if code := remove("target.jsonl", s.Token); code != http.StatusOK {
		t.Fatalf("retry after repairing the index: %d", code)
	}
	if _, err := os.Stat(filepath.Join(root, logPath)); !os.IsNotExist(err) {
		t.Fatalf("log survived deletion: %v", err)
	}
	raw, err := os.ReadFile(filepath.Join(root, metaPath))
	if err != nil || strings.Contains(string(raw), "target") || !strings.Contains(string(raw), "9007199254740993") {
		t.Fatalf("unrelated metadata was changed: %s, %v", raw, err)
	}

	// Represent a crash after removing the log but before publishing the index.
	putFolderIntegration(t, root, metaPath, meta)
	if code := remove("target.jsonl", s.Token); code != http.StatusOK {
		t.Fatalf("retry after removing the log: %d", code)
	}
	assertIntegrationBytes(t, root, metaPath, string(raw))

	r := httptest.NewRequest(http.MethodPut, "/api/agent/session-metadata/other", strings.NewReader(`{"kind":"task"}`))
	r.Header.Set("Authorization", "Bearer "+s.Token)
	w := httptest.NewRecorder()
	handler.ServeHTTP(w, r)
	if w.Code != http.StatusOK {
		t.Fatalf("reclassification: %d %s", w.Code, w.Body)
	}
	assertIntegrationBytes(t, root, metaPath, `{"other":{"extension":{"value":9007199254740993},"kind":"task"}}`)
}

func TestFolderSessionCacheCannotUndoLocalReassignment(t *testing.T) {
	root, data := t.TempDir(), t.TempDir()
	sync := &datasync.Service{Roots: datasync.Roots{Library: root, Data: data}}
	if _, err := sync.Configure(context.Background(), datasync.Settings{Kind: "folder", LocalFolder: t.TempDir(), CourseIDs: []string{"old"}}); err != nil {
		t.Fatal(err)
	}
	dir := filepath.Join(data, "agent", "course-sessions")
	if err := os.MkdirAll(dir, 0700); err != nil {
		t.Fatal(err)
	}
	global := filepath.Join(data, "agent", "sessions-meta.json")
	if err := os.WriteFile(global, []byte(`{"moved":{"course_id":"new","kind":"course"},"ordinary":{"kind":"chat"}}`), 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "old.json"), []byte(`{"moved":{"course_id":"old"},"ordinary":{"course_id":"old"},"received":{"course_id":"old","kind":"course"}}`), 0600); err != nil {
		t.Fatal(err)
	}
	if err := sync.MergeFolderSessionMetadata(); err != nil {
		t.Fatal(err)
	}
	b, err := os.ReadFile(global)
	if err != nil {
		t.Fatal(err)
	}
	var meta map[string]map[string]string
	if err := json.Unmarshal(b, &meta); err != nil {
		t.Fatal(err)
	}
	if meta["moved"]["course_id"] != "new" || meta["ordinary"]["kind"] != "chat" || meta["ordinary"]["course_id"] != "" || meta["received"]["course_id"] != "old" {
		t.Fatalf("wrong merged metadata: %s", b)
	}
	before, err := os.Stat(global)
	if err != nil {
		t.Fatal(err)
	}
	if err := sync.MergeFolderSessionMetadata(); err != nil {
		t.Fatal(err)
	}
	after, err := os.Stat(global)
	if err != nil {
		t.Fatal(err)
	}
	if !os.SameFile(before, after) {
		t.Fatal("an unchanged course cache replaced the assistant's metadata file")
	}
}
