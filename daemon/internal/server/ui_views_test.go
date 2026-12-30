package server

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

const testView = "0123456789abcdef0123456789abcdef"

func TestChangingWhatIsShownMakesTheOldViewStale(t *testing.T) {
	var views uiViews
	now := time.Now()
	shown := uiView{Page: "canvas", Foreground: true, Canvas: "c1", Cards: []string{"pdf"}, Document: &uiDocument{"pdf", 3}}
	first, err := views.report(testView, shown, now)
	if err != nil {
		t.Fatal(err)
	}
	moved := shown
	moved.Viewport, moved.Foreground, moved.Player = []float64{0, 0, 10, 10}, false, &uiPlayer{"l1", 5000, true}
	same, _ := views.report(testView, moved, now.Add(time.Second))
	if same.Epoch != first.Epoch || views.snapshot(first.Epoch, now, nil).State != "done" {
		t.Fatal("panning, focus or playback replaced the view")
	}
	for name, change := range map[string]func(*uiView){
		"page":      func(v *uiView) { v.Document = &uiDocument{"pdf", 4} },
		"selection": func(v *uiView) { v.Cards = []string{"other"} },
		"ink":       func(v *uiView) { v.Strokes = 2 },
		"route":     func(v *uiView) { *v = uiView{Page: "schedule"} },
		"canvas":    func(v *uiView) { v.Canvas = "c2" },
	} {
		next := shown
		change(&next)
		changed, _ := views.report(testView, next, now)
		got := views.snapshot(first.Epoch, now, nil)
		if got.State != "stale" || len(got.Views) != 1 || got.Views[0].Epoch != changed.Epoch {
			t.Fatalf("%s: %+v", name, got)
		}
		if first, err = views.report(testView, shown, now); err != nil {
			t.Fatal(err)
		}
	}
	if got := views.snapshot("", now.Add(uiViewLease), nil); len(got.Views) != 0 {
		t.Fatal("an abandoned window kept its view")
	}
}

func TestViewReportsCarryNoContent(t *testing.T) {
	f := newAppFixture(t)
	path := "/api/ui/views/" + testView
	f.call("PUT", path, f.server.Token, map[string]any{"page": "canvas", "canvas_id": "c1"}, 200)
	f.call("PUT", path, f.server.ScheduledToken, map[string]any{"page": "canvas"}, 403)
	f.call("GET", "/api/ui/snapshot", f.server.ScheduledToken, nil, 403)
	f.call("PUT", "/api/ui/views/short", f.server.Token, map[string]any{"page": "canvas"}, 400)
	for _, body := range []map[string]any{
		{"page": "canvas", "text": "typed"},
		{"page": "我的课程"},
		{"page": "canvas", "document": map[string]any{"card_id": "pdf", "page": 0}},
		{"page": "canvas", "canvas_id": strings.Repeat("a", 300)},
		{"page": "canvas", "viewport": []float64{0, 0, 0, 0}},
	} {
		f.call("PUT", path, f.server.Token, body, 400)
	}
}

// The app reports its view every few seconds, and a save starts a full scan.
func TestAViewReportIsNotASave(t *testing.T) {
	s := folderIntegratedServer(t, t.TempDir())
	saved := filepath.Join(s.Data.Roots.Data, "sync.json")
	pending := func() bool {
		t.Helper()
		raw, err := os.ReadFile(saved)
		if err != nil {
			t.Fatal(err)
		}
		var state struct {
			Pending bool `json:"pending_save"`
		}
		if err = json.Unmarshal(raw, &state); err != nil {
			t.Fatal(err)
		}
		return state.Pending
	}
	if _, err := s.Data.Sync(t.Context()); err != nil || pending() {
		t.Fatalf("a finished sync left a pending save: %v", err)
	}
	homeJSON(t, s, "PUT", "/api/ui/views/"+testView, map[string]any{"page": "home", "foreground": true}, nil)
	if pending() {
		t.Fatal("a view report counted as a save")
	}
	homeJSON(t, s, "POST", "/api/canvases", map[string]string{"title": "New"}, nil)
	if !pending() {
		t.Fatal("a new canvas did not count as a save")
	}
}

func TestExternalSnapshotShowsOnlyGrantedCanvases(t *testing.T) {
	f := newAppFixture(t)
	key := f.grant()["key"].(string)
	report := func(canvas string) {
		f.call("PUT", "/api/ui/views/"+testView, f.server.Token, map[string]any{
			"page": "canvas", "foreground": true, "canvas_id": canvas, "lecture_id": "math-1",
			"selected_cards": []string{"card"}, "note_id": "private",
			"player": map[string]any{"lecture_id": "science-1", "position_ms": 10, "playing": true},
		}, 200)
	}
	views := func(key string, args map[string]any) (string, []any) {
		t.Helper()
		got := f.tool(key, "ui_snapshot", args, 200).(map[string]any)
		return got["state"].(string), got["views"].([]any)
	}
	report("private-canvas")
	if _, seen := views(key, map[string]any{}); len(seen) != 0 {
		t.Fatal("an unpaired session saw a view", seen)
	}
	canvas, scope := f.createBound(key)
	report(canvas)
	var epoch string
	for name, credential := range map[string]string{"catalog": key, "workspace": scope} {
		_, seen := views(credential, map[string]any{})
		if len(seen) != 1 {
			t.Fatal(name, seen)
		}
		v := seen[0].(map[string]any)
		if v["canvas_id"] != canvas || v["note_id"] != nil || v["player"] != nil {
			t.Fatal(name, v)
		}
		epoch = v["epoch"].(string)
	}
	if _, seen := views(f.grant()["key"].(string), map[string]any{}); len(seen) != 0 {
		t.Fatal("another session inherited the grant")
	}
	report("private-canvas")
	if state, seen := views(scope, map[string]any{"expected_epoch": epoch}); state != "stale" || len(seen) != 0 {
		t.Fatal("a page the client may not read leaked", state, seen)
	}
}
