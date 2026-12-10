package server

import (
	"bytes"
	"crypto/sha256"
	"encoding/json"
	"io"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func TestWorkspaceIdleLeaseTracksOnlyValidScopedActivity(t *testing.T) {
	for _, tc := range []struct {
		name    string
		trusted bool
		idle    time.Duration
	}{{"default", false, 30 * time.Minute}, {"trusted", true, time.Hour}} {
		t.Run(tc.name, func(t *testing.T) {
			f := newAppFixture(t)
			catalog := f.grant()
			key := catalog["key"].(string)
			other := f.grant()["key"].(string)
			unrelated := sha256.Sum256([]byte(other))
			catalogUntil := f.server.bridge.grants[sha256.Sum256([]byte(key))].Until
			original := f.server.bridge.grants[unrelated]
			canvas, scope := f.bindWithTrust(key, "create_canvas", map[string]any{"title": "Drafts", "course_id": "math"}, tc.trusted)
			h := sha256.Sum256([]byte(scope))
			c := sha256.Sum256([]byte(key))
			s := f.server
			setDeadline := func(until time.Time) {
				t.Helper()
				for _, hash := range [][32]byte{h} {
					v := s.bridge.grants[hash]
					v.Until = until
					s.bridge.grants[hash] = v
				}
				d := s.desk.keys[h]
				d.Expires = until
				s.desk.keys[h] = d
			}
			checkWindow := func() {
				t.Helper()
				until := s.bridge.grants[h].Until
				if delta := time.Until(until); delta > tc.idle || delta < tc.idle-time.Minute {
					t.Fatalf("idle window %v", delta)
				}
				if until != s.desk.keys[h].Expires || catalogUntil != s.bridge.grants[c].Until || original != s.bridge.grants[unrelated] {
					t.Fatal("lease registries diverged or another session renewed")
				}
			}
			checkWindow()
			soon := time.Now().Add(time.Minute)
			setDeadline(soon)
			f.tool(key, "list_courses", map[string]any{}, 200)
			f.call("POST", "/desk/tool/canvas_map", scope, map[string]int{"offset": -1}, 400)
			if !s.bridge.grants[h].Until.Equal(soon) {
				t.Fatal("discovery or invalid request renewed")
			}
			f.call("POST", "/desk/tool/canvas_map", scope, map[string]int{}, 200)
			checkWindow()
			setDeadline(soon)
			f.tool(scope, "list_folder", map[string]any{}, 200)
			checkWindow()
			if !tc.trusted {
				// A longer catalog deadline from another approved binding must
				// not shorten or extend this workspace's independent window.
				longer := s.bridge.grants[c]
				longer.Until = time.Now().Add(time.Hour)
				s.bridge.grants[c] = longer
				f.tool(scope, "list_folder", map[string]any{}, 200)
				if s.bridge.grants[c] != longer || time.Until(s.bridge.grants[h].Until) > canvasIdle {
					t.Fatal("independent deadlines changed")
				}
			}
			sessions := "/api/desk-bridge/sessions?canvas_id=" + canvas
			f.call("GET", sessions, scope, nil, 401)
			list := f.call("GET", sessions, s.Token, nil, 200).([]any)
			if len(list) != 1 || list[0].(map[string]any)["id"] != catalog["session"] || len(list[0].(map[string]any)) != 3 {
				t.Fatalf("unexpected session list %v", list)
			}
			lease := s.bridge.grants[h]
			limit := workspaceLifetime
			if tc.trusted {
				limit = trustedWorkspaceLifetime
			}
			lease.IssuedAt = time.Now().Add(-limit + time.Minute)
			s.bridge.grants[h] = lease
			legacy := s.desk.keys[h]
			legacy.IssuedAt = lease.IssuedAt
			s.desk.keys[h] = legacy
			f.call("POST", "/desk/tool/canvas_map", scope, map[string]int{}, 200)
			if !s.desk.keys[h].Expires.Equal(lease.IssuedAt.Add(limit)) || s.bridge.grants[h].Until != s.desk.keys[h].Expires {
				t.Fatal("absolute workspace deadline changed")
			}
			setDeadline(time.Now().Add(-time.Second))
			f.call("POST", "/desk/tool/canvas_map", scope, map[string]any{}, 401)
			f.tool(scope, "list_folder", map[string]any{}, 401)
			if len(f.call("GET", sessions, s.Token, nil, 200).([]any)) != 0 {
				t.Fatal("expired session remained visible")
			}
		})
	}
}

func TestTrustedCanvasStillRequiresEveryForegroundDecision(t *testing.T) {
	f := newAppFixture(t)
	grant := f.grant()
	key := grant["key"].(string)
	canvas, scope := f.bindWithTrust(key, "create_canvas", map[string]any{"title": "Lesson", "course_id": "math"}, true)
	pending := func(result map[string]any) {
		t.Helper()
		if result["state"] != "pending" || result["receipt"] != nil || result["binding"] != nil {
			t.Fatalf("action applied before approval: %v", result)
		}
	}
	other, err := f.server.Lib.CreateCanvas(t.Context(), "Other canvas", nil)
	if err != nil {
		t.Fatal(err)
	}
	pending(f.tool(key, "open_canvas", map[string]string{"canvas_id": other.ID}, 200).(map[string]any))
	pending(f.tool(scope, "request_lecture_download", map[string]any{"lecture_ids": []string{"math-1", "math-1"}, "kinds": []string{"video"}}, 200).(map[string]any))
	pending(f.tool(scope, "propose_schedule", map[string]string{"title": "Review", "due_date": "2027-01-01", "kind": "task"}, 200).(map[string]any))
	draft := boundDraft(f, scope, []map[string]any{{"op": "add", "id": "handout", "layer": "main", "text": "Review this note", "title": "Handout", "x": 10, "y": 10}}, 200)
	pending(draft)
	doc, err := f.server.documentFor(t.Context(), canvas)
	if err != nil {
		t.Fatal(err)
	}
	for _, card := range doc.Objects {
		if card.ID == "handout" {
			t.Fatal("draft already visible")
		}
	}
	// Navigating away and returning cannot resurrect trust in the old focus epoch.
	focus := "/api/desk/notebook/" + strings.TrimPrefix(canvas, "nb:") + "/focus/" + strings.Repeat("a", 32)
	f.call("POST", focus+"/close", f.server.Token, nil, 200)
	f.call("POST", focus+"/open", f.server.Token, nil, 200)
	f.call("POST", "/desk/tool/canvas_map", scope, map[string]any{}, 401)
	pending(f.tool(key, "open_canvas", map[string]string{"canvas_id": canvas}, 200).(map[string]any))
	_, newScope := f.bindWithTrust(key, "open_canvas", map[string]any{"canvas_id": canvas}, true)
	var actionID string
	for id, a := range f.server.bridge.actions {
		if a.Binding["key"] == newScope {
			actionID = id
		}
	}
	if actionID == "" {
		t.Fatal("missing binding")
	}
	f.call("DELETE", "/api/desk-bridge/sessions/"+grant["session"].(string), f.server.Token, nil, 200)
	f.call("POST", "/desk/tool/canvas_map", newScope, map[string]any{}, 401)
	f.tool(key, "list_courses", map[string]any{}, 401)
	f.tool(key, "get_action_status", map[string]string{"request_id": actionID}, 401)
	if result := f.server.actionStatus(f.server.bridge.actions[actionID]); result["binding"] != nil {
		t.Fatal("revoked binding disclosed")
	}
}

type afterAdmissionReader struct {
	io.Reader
	until time.Time
}

func (b afterAdmissionReader) Read(p []byte) (int, error) {
	time.Sleep(time.Until(b.until))
	return b.Reader.Read(p)
}

func TestCommittedDraftSurvivesFocusExpiryDuringDispatch(t *testing.T) {
	f := newAppFixture(t)
	_, scope := f.createBound(f.grant()["key"].(string))
	m := f.call("POST", "/desk/tool/canvas_map", scope, map[string]int{}, 200).(map[string]any)
	raw, _ := json.Marshal(map[string]any{"base": m["base"], "title": "Review", "operations": []map[string]any{{"op": "add", "id": "note", "layer": "main", "title": "Note", "text": "Read", "x": 10, "y": 10}}})
	until := time.Now().Add(250 * time.Millisecond)
	f.server.desk.focus.until = until
	r := httptest.NewRequest("POST", "/desk/tool/propose", afterAdmissionReader{bytes.NewReader(raw), until})
	r.RemoteAddr = "127.0.0.1:1212"
	r.Host = "127.0.0.1:4321"
	r.Header.Set("Authorization", "Bearer "+scope)
	w := httptest.NewRecorder()
	f.handler.ServeHTTP(w, r)
	if w.Code != 200 || w.Header().Get("X-Coursive-Lease-Status") != "expired" || !strings.Contains(w.Body.String(), "pending") {
		t.Fatalf("lost committed draft: %d %s", w.Code, w.Body.String())
	}
	f.call("POST", "/desk/tool/canvas_map", scope, map[string]int{}, 401)
}
