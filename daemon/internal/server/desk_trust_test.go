package server

import (
	"context"
	"encoding/json"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/store"
	"github.com/walkerkiller/coursive/daemon/internal/vault"
)

const trustRoute = "/api/desk-bridge/trust"

func (f *appFixture) policy(mode string) map[string]any {
	f.t.Helper()
	return f.call("PUT", trustRoute, f.server.Token, map[string]string{"mode": mode}, 200).(map[string]any)
}
func (f *appFixture) focusNotebook(id string) {
	f.t.Helper()
	f.call("POST", "/api/desk/notebook/"+strings.TrimPrefix(id, "nb:")+"/focus/"+strings.Repeat("a", 32)+"/open", f.server.Token, nil, 200)
}
func (f *appFixture) currentPair() string {
	f.t.Helper()
	data, err := os.ReadFile(f.server.DeskPairFile)
	if err != nil {
		f.t.Fatal(err)
	}
	var desc struct{ Pair string }
	if err := json.Unmarshal(data, &desc); err != nil {
		f.t.Fatal(err)
	}
	return desc.Pair
}
func TestLocalTrustSurvivesRestartAndRevokesIssuedAuthority(t *testing.T) {
	f := newAppFixture(t)
	for _, mode := range []string{"ask", "canvas", "full", "ask"} {
		f.policy(mode)
		restarted := &Server{}
		if err := restarted.loadDeskTrust(filepath.Join(filepath.Dir(f.server.DeskPairFile), "app-desk.json")); err != nil || restarted.bridge.trust.Mode != mode {
			t.Fatalf("restart: %v %v", restarted.bridge.trust, err)
		}
	}
	remote := httptest.NewRequest("GET", trustRoute, nil)
	remote.Host = "127.0.0.1:1234"
	remote.RemoteAddr = "192.0.2.7:1234"
	remote.Header.Set("Authorization", "Bearer "+f.server.Token)
	denied := httptest.NewRecorder()
	f.handler.ServeHTTP(denied, remote)
	if denied.Code != 403 {
		t.Fatal("accepted non-loopback trust settings request", denied.Code)
	}
	discovery := f.grant()["key"].(string)
	f.call("PUT", trustRoute, discovery, map[string]string{"mode": "full"}, 401)
	f.call("PUT", trustRoute, f.server.ScheduledToken, map[string]string{"mode": "full"}, 403)
	f.call("PUT", trustRoute, "", map[string]string{"mode": "full"}, 401)
	canvas, scope := f.createBound(discovery)
	f.policy("canvas")
	f.tool(discovery, "list_courses", nil, 401)
	f.call("POST", "/desk/tool/canvas_map", scope, map[string]any{}, 401)
	discovery = f.grant()["key"].(string)
	f.call("POST", "/desk/app/bind", discovery, map[string]string{"pair": f.currentPair()}, 403)
	same := f.tool(discovery, "open_canvas", map[string]string{"canvas_id": canvas}, 200).(map[string]any)
	if same["state"] != "accepted" {
		t.Fatal("remembered open requires review")
	}
	other, err := f.server.Lib.CreateCanvas(t.Context(), "Other", []string{"math"})
	if err != nil {
		t.Fatal(err)
	}
	outside := f.tool(discovery, "open_canvas", map[string]string{"canvas_id": other.ID}, 200).(map[string]any)
	if outside["state"] != "pending" {
		t.Fatal("exact scope widened to a course")
	}
	f.call("PUT", trustRoute, f.server.Token, map[string]string{"mode": "canvas", "course": "science"}, 403)
	f.call("PUT", trustRoute, f.server.Token, map[string]string{"mode": "canvas", "course": "math"}, 200)
	discovery = f.grant()["key"].(string)
	courseOpen := f.tool(discovery, "open_canvas", map[string]string{"canvas_id": other.ID}, 200).(map[string]any)
	if courseOpen["receipt"] == nil {
		t.Fatal("course was not authorized")
	}
	f.focusNotebook(other.ID)
	status := f.tool(discovery, "get_action_status", map[string]any{"request_id": courseOpen["request_id"]}, 200).(map[string]any)
	if status["state"] != "accepted" {
		t.Fatal("missing foreground binding")
	}
	f.policy("full")
	restored := f.policy("canvas")["policy"].(map[string]any)
	if restored["canvas"] != canvas || restored["course"] != "math" {
		t.Fatal("lost explicitly remembered scope", restored)
	}
	f.policy("full")
	discovery = f.grant()["key"].(string)
	f.call("POST", "/desk/app/bind", "unpaired", map[string]string{"pair": f.currentPair()}, 401)
	binding := f.call("POST", "/desk/app/bind", discovery, map[string]string{"pair": f.currentPair()}, 200).(map[string]any)
	scope = binding["key"].(string)
	f.call("POST", "/desk/tool/canvas_map", scope, map[string]any{}, 200)
	draft := boundDraft(f, scope, []map[string]any{{"op": "add", "id": "handout", "layer": "main", "text": "private note body", "title": "Private", "x": 10, "y": 10}}, 200)
	if draft["state"] != "accepted" || draft["receipt_id"] == nil {
		t.Fatal("full policy did not commit", draft)
	}
	doc, err := f.server.documentFor(t.Context(), other.ID)
	if err != nil || len(doc.Objects) != 1 {
		t.Fatal("missing committed card", err)
	}
	f.server.bridge.download = func(context.Context, string, []string) ([]store.Job, error) {
		return []store.Job{{ID: "fixture-job"}}, nil
	}
	for _, v := range []struct {
		name string
		args any
	}{
		{"request_lecture_download", map[string]any{"lecture_ids": []string{"math-1"}, "kinds": []string{"slides"}}},
		{"propose_schedule", map[string]string{"title": "Private calendar", "due_date": "2027-01-01", "kind": "task"}},
	} {
		row := f.tool(scope, v.name, v.args, 200).(map[string]any)
		if row["state"] != "accepted" || row["receipt"] == nil {
			t.Fatal(v.name, row)
		}
	}
	f.focusNotebook(canvas)
	f.call("POST", "/desk/tool/canvas_map", scope, map[string]any{}, 401)
	binding = f.call("POST", "/desk/app/bind", discovery, map[string]string{"pair": f.currentPair()}, 200).(map[string]any)
	scope = binding["key"].(string)
	if binding["canvas_id"] != canvas {
		t.Fatal("not following foreground")
	}
	created := f.tool(discovery, "create_canvas", map[string]any{"title": "Private canvas", "open_in_app": false}, 200).(map[string]any)
	if created["state"] != "accepted" {
		t.Fatal("creation blocked")
	}
	for i := 0; i < 50; i++ {
		f.call("POST", "/desk/tool/canvas_map", scope, map[string]any{}, 200)
	}
	recent := f.call("GET", trustRoute, f.server.Token, nil, 200).(map[string]any)["recent"].([]any)
	found := false
	for _, raw := range recent {
		row := raw.(map[string]any)
		if row["action"] == "canvas_map" {
			t.Fatal("read entered write history")
		}
		if row["action"] == "propose" && row["result"] == "accepted" {
			found = row["summary"] != nil
		}
	}
	if !found {
		t.Fatal("missing proposal after polling")
	}
	f.policy("ask")
	f.call("POST", "/desk/tool/canvas_map", scope, map[string]any{}, 401)
	f.tool(discovery, "list_courses", nil, 401)
	key := f.grant()["key"].(string)
	f.call("POST", "/desk/app/bind", key, map[string]string{"pair": f.currentPair()}, 403)
	open := f.tool(key, "open_canvas", map[string]string{"canvas_id": canvas}, 200).(map[string]any)
	if open["state"] != "pending" || open["receipt"] != nil {
		t.Fatal("new discovery still trusted")
	}
}

func TestDeskPolicyRequiresValidAuthentication(t *testing.T) {
	f := newAppFixture(t)
	canvas, _ := f.createBound(f.grant()["key"].(string))
	f.policy("full")
	path := f.server.bridge.trustPath
	signed, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	var original signedDeskPolicy
	if err = json.Unmarshal(signed, &original); err != nil {
		t.Fatal(err)
	}
	modified, _ := json.Marshal(signedDeskPolicy{json.RawMessage(`{"mode":"canvas"}`), original.MAC})
	unknown := json.RawMessage(`{"mode":"unknown"}`)
	mac, err := vault.DeskPolicyMAC(unknown)
	if err != nil {
		t.Fatal(err)
	}
	unknownEnvelope, _ := json.Marshal(signedDeskPolicy{unknown, mac})
	for _, data := range [][]byte{nil, []byte("{"), []byte(`{"mode":"full"}`), modified, unknownEnvelope} {
		if err := os.WriteFile(path, data, 0600); err != nil {
			t.Fatal(err)
		}
		f.restartBridge()
		if got := f.server.bridge.trust.Mode; got != "ask" {
			t.Fatalf("mode = %q", got)
		}
		key := f.grant()["key"].(string)
		f.focusNotebook(canvas)
		f.call("POST", "/desk/app/bind", key, map[string]string{"pair": f.currentPair()}, 403)
	}
}

func (f *appFixture) restartBridge() {
	f.t.Helper()
	previous := f.server
	// Use the same library and durable runtime directory with completely fresh
	// policy, journal, grant and focus state.
	f.server = &Server{Token: previous.Token, ScheduledToken: previous.ScheduledToken,
		Agent: previous.Agent, Bus: previous.Bus, St: previous.St, Lib: previous.Lib, Ctx: previous.Ctx,
		DeskOrigin: previous.DeskOrigin, DeskPairFile: previous.DeskPairFile}
	f.handler = f.server.Handler()
	file := filepath.Join(filepath.Dir(f.server.DeskPairFile), "app-desk.json")
	cleanup, err := f.server.EnableAppBridge(file)
	if err != nil {
		f.t.Fatal(err)
	}
	f.t.Cleanup(cleanup)
	data, err := os.ReadFile(file)
	if err != nil {
		f.t.Fatal(err)
	}
	var desc struct{ Pair string }
	if err := json.Unmarshal(data, &desc); err != nil {
		f.t.Fatal(err)
	}
	f.pair = desc.Pair
}

func TestMenuRevocationRequiresApprovalAfterReattach(t *testing.T) {
	for _, mode := range []string{"canvas", "full"} {
		t.Run(mode, func(t *testing.T) {
			f := newAppFixture(t)
			canvas, _ := f.createBound(f.grant()["key"].(string))
			f.policy(mode)
			g := f.grant()
			key := g["key"].(string)
			opened := f.tool(key, "open_canvas", map[string]string{"canvas_id": canvas}, 200).(map[string]any)
			if opened["state"] != "accepted" {
				t.Fatal(opened["state"])
			}
			f.call("DELETE", "/api/desk-bridge/sessions/"+g["session"].(string), f.server.Token, nil, 200)
			f.tool(key, "list_courses", nil, 401)
			for _, restart := range []bool{false, true} {
				if restart {
					f.restartBridge()
					f.focusNotebook(canvas)
				}
				fresh := f.grant()["key"].(string)
				f.call("POST", "/desk/app/bind", fresh, map[string]string{"pair": f.currentPair()}, 403)
				row := f.tool(fresh, "open_canvas", map[string]string{"canvas_id": canvas}, 200).(map[string]any)
				if row["state"] != "pending" || row["binding"] != nil {
					t.Fatal("missing fresh review", row["state"])
				}
			}
		})
	}
}

func TestCourseChoiceKeepsRememberedCanvas(t *testing.T) {
	f := newAppFixture(t)
	canvas, _ := f.createBound(f.grant()["key"].(string))
	f.policy("canvas")
	other, err := f.server.Lib.CreateCanvas(t.Context(), "Other", []string{"science"})
	if err != nil {
		t.Fatal(err)
	}
	f.focusNotebook(other.ID)
	for _, course := range []string{"math", ""} {
		row := f.call("PUT", trustRoute, f.server.Token, map[string]string{"mode": "canvas", "course": course}, 200).(map[string]any)
		if row["policy"].(map[string]any)["canvas"] != canvas {
			t.Fatal("remembered canvas changed")
		}
	}
	f.call("PUT", trustRoute, f.server.Token, map[string]string{"mode": "canvas", "course": "science"}, 403)
}

func TestImportAuditSurvivesPollingAndRestart(t *testing.T) {
	f := newAppFixture(t)
	canvas, scope := f.createBound(f.grant()["key"].(string))
	dir, err := filepath.EvalSymlinks(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	file := filepath.Join(dir, "notes.md")
	if err := os.WriteFile(file, []byte("private body"), 0600); err != nil {
		t.Fatal(err)
	}
	review := f.tool(scope, "import_materials", map[string]any{"paths": []string{file}, "canvas_id": canvas}, 200).(map[string]any)
	f.decide(review["request_id"].(string), "accept")
	for i := 0; i < 50; i++ {
		f.call("POST", "/desk/tool/canvas_map", scope, map[string]any{}, 200)
	}
	f.restartBridge()
	recent := f.call("GET", trustRoute, f.server.Token, nil, 200).(map[string]any)["recent"].([]any)
	for _, raw := range recent {
		e := raw.(map[string]any)
		if e["action"] == "import_materials" && e["target"] == canvas && e["result"] == "accepted" && e["summary"] == "1 个文件 · notes.md" {
			data, err := os.ReadFile(f.server.bridge.audit.path)
			if err != nil || strings.Contains(string(data), dir) || strings.Contains(string(data), "private body") || strings.Contains(string(data), "canvas_map") {
				t.Fatal("audit contents", err)
			}
			return
		}
	}
	t.Fatal("missing import after restart")
}

func TestDeskAuditRetention(t *testing.T) {
	path := filepath.Join(t.TempDir(), "audit.jsonl")
	a := deskAudit{}
	if err := a.open(path); err != nil {
		t.Fatal(err)
	}
	a.rows = append(a.rows, deskAuditEntry{Time: time.Now().Add(-31 * 24 * time.Hour), Action: "expired"})
	for i := 0; i < deskAuditLimit; i++ {
		a.rows = append(a.rows, deskAuditEntry{Time: time.Now(), Action: "current"})
	}
	a.record("new", "", "accepted", "")
	reopened := deskAudit{}
	if err := reopened.open(path); err != nil {
		t.Fatal(err)
	}
	rows, err := reopened.entries()
	if err != nil || len(rows) > deskAuditLimit || rows[0].Action != "new" {
		t.Fatal(len(rows), err)
	}
	for _, e := range rows {
		if e.Action == "expired" {
			t.Fatal("expired entry retained")
		}
	}
}
