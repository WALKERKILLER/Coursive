package server

import (
	"bufio"
	"context"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/datasync"
)

func TestAssistantAndImportPreserveEachOthersSessions(t *testing.T) {
	for _, action := range []string{"set", "forget", "retry"} {
		t.Run(action, func(t *testing.T) {
			s := folderIntegratedServer(t, t.TempDir())
			s.SessionIndexKey = "host-fixture"
			httpServer := httptest.NewServer(s.Handler())
			defer httpServer.Close()
			root := s.Data.Roots.Data
			putFolderIntegration(t, root, "agent/course-sessions/pilot.json", `{"imported":{"kind":"course","course_id":"pilot"}}`)
			putFolderIntegration(t, root, "agent/sessions-meta.json", `{"local":{"kind":"chat"},"other":{"kind":"chat","legacy":"keep","number":9007199254740993}}`)
			ctx, cancel := context.WithTimeout(t.Context(), 20*time.Second)
			defer cancel()
			cmd := exec.CommandContext(ctx, "node", "testdata/session-index.mjs", filepath.Join(root, "agent"), action)
			cmd.Env = append(os.Environ(), "COURSIVE_URL="+httpServer.URL, "COURSIVE_TOKEN="+s.Token, "COURSIVE_SESSION_INDEX_KEY="+s.SessionIndexKey)
			cmd.Stderr = os.Stderr
			input, err := cmd.StdinPipe()
			if err != nil {
				t.Fatal(err)
			}
			defer input.Close()
			output, err := cmd.StdoutPipe()
			if err != nil {
				t.Fatal(err)
			}
			if err := cmd.Start(); err != nil {
				t.Fatal(err)
			}
			defer func() {
				if cmd.ProcessState == nil {
					cancel()
					cmd.Wait()
				}
			}()
			reader := bufio.NewReader(output)
			barrier := func(name string) {
				t.Helper()
				if line, err := reader.ReadString('\n'); line != name+"\n" || err != nil {
					t.Fatalf("host barrier %s = %q, %v", name, line, err)
				}
			}
			resume := func() {
				t.Helper()
				if _, err := input.Write([]byte("resume\n")); err != nil {
					t.Fatal(err)
				}
			}
			barrier("read-index")
			if _, err := s.Data.MergeSessionMetadata(map[string]string{"pilot": filepath.Join(root, "agent/course-sessions/pilot.json")}); err != nil {
				t.Fatal(err)
			}
			if action == "retry" {
				index := filepath.Join(root, "agent/sessions-meta.json")
				saved, err := os.ReadFile(index)
				if err != nil {
					t.Fatal(err)
				}
				putFolderIntegration(t, root, "agent/sessions-meta.json", "null")
				resume()
				barrier("retry-index")
				assertIntegrationBytes(t, root, "agent/sessions-meta.json", "null")
				putFolderIntegration(t, root, "agent/sessions-meta.json", string(saved))
			}
			resume()
			input.Close()
			if err := cmd.Wait(); err != nil {
				t.Fatal(err)
			}
			meta, err := datasync.ReadFolderSessionMetadata(filepath.Join(root, "agent", "sessions-meta.json"))
			if err != nil {
				t.Fatal(err)
			}
			raw, err := os.ReadFile(filepath.Join(root, "agent", "sessions-meta.json"))
			if err != nil || !strings.Contains(string(raw), "9007199254740993") {
				t.Fatal("legacy integer changed", err)
			}
			local, exists := meta["local"]
			if meta["imported"]["course_id"] != "pilot" || meta["other"]["legacy"] != "keep" || (action != "forget" && local["course_id"] != "pilot") || (action == "forget" && exists) {
				t.Fatalf("session index after %s: %+v", action, meta)
			}
		})
	}
}

func TestSessionIndexRejectsUnauthorizedAndCorruptWrites(t *testing.T) {
	s := folderIntegratedServer(t, t.TempDir())
	s.SessionIndexKey = "host-fixture"
	putFolderIntegration(t, s.Data.Roots.Data, "agent/sessions-meta.json", "null")
	req := func(hostKey, body string) int {
		r := httptest.NewRequest(http.MethodPut, "/api/agent/session-index/one", strings.NewReader(body))
		r.Header.Set("Authorization", "Bearer "+s.Token)
		r.Header.Set("X-Coursive-Session-Index", hostKey)
		w := httptest.NewRecorder()
		s.Handler().ServeHTTP(w, r)
		return w.Code
	}
	const body = `{"kind":"course","course_id":"pilot"}`
	if status := req("", body); status != http.StatusForbidden {
		t.Fatalf("app-only status %d", status)
	}
	if status := req(s.SessionIndexKey, `{"kind":"unknown"}`); status != http.StatusBadRequest {
		t.Fatalf("invalid kind status %d", status)
	}
	if status := req(s.SessionIndexKey, body); status < 400 {
		t.Fatalf("corrupt index status %d", status)
	}
	assertIntegrationBytes(t, s.Data.Roots.Data, "agent/sessions-meta.json", "null")
	putFolderIntegration(t, s.Data.Roots.Data, "agent/sessions-meta.json", "{}")
	if status := req(s.SessionIndexKey, body); status != http.StatusOK {
		t.Fatalf("retry status %d", status)
	}
}

func TestFolderSessionIndexWriteFailureRetriesBeforePublication(t *testing.T) {
	exchange := t.TempDir()
	a, b := folderIntegratedServer(t, exchange), folderIntegratedServer(t, exchange)
	putFolderIntegration(t, a.Lib.Root, "courses/pilot/course.json", `{"id":"pilot"}`)
	putFolderIntegration(t, a.Data.Roots.Data, "agent/sessions-meta.json", `{"shared":{"kind":"course","course_id":"pilot"}}`)
	const session = "{\"type\":\"session\",\"id\":\"shared\"}\n"
	putFolderIntegration(t, a.Data.Roots.Data, "agent/sessions/shared.jsonl", session)
	syncIntegrated(t, a)
	dir := filepath.Join(b.Data.Roots.Data, "agent")
	putFolderIntegration(t, dir, "existing.json", `{"private":{"kind":"chat"}}`)
	index := filepath.Join(dir, "sessions-meta.json")
	if err := os.Symlink(filepath.Join(dir, "existing.json"), index); err != nil {
		if os.IsPermission(err) {
			t.Skip("symlink privilege unavailable")
		}
		t.Fatal(err)
	}
	result, err := b.Data.Sync(b.Ctx)
	if err == nil || result.Error == "" || b.Data.Status().Last.Error == "" {
		t.Fatalf("failed merge reported as successful: %+v, %v", result, err)
	}
	assertIntegrationBytes(t, dir, "existing.json", `{"private":{"kind":"chat"}}`)
	if _, err := os.Stat(filepath.Join(dir, "sessions", "shared.jsonl")); !os.IsNotExist(err) {
		t.Fatalf("incoming session installed before ownership was recorded: %v", err)
	}
	if err := os.Remove(index); err != nil {
		t.Fatal(err)
	}
	if err := os.Rename(filepath.Join(dir, "existing.json"), index); err != nil {
		t.Fatal(err)
	}
	syncIntegrated(t, b)
	meta, err := datasync.ReadFolderSessionMetadata(index)
	if err != nil || meta["private"]["kind"] != "chat" || meta["shared"]["course_id"] != "pilot" {
		t.Fatalf("retried session metadata = %+v, %v", meta, err)
	}
	assertIntegrationBytes(t, dir, "sessions/shared.jsonl", session)
}
