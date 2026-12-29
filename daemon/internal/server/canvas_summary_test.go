package server

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"slices"
	"testing"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/datasync"
)

func TestCanvasSummaryPage(t *testing.T) {
	f := newAppFixture(t)
	for i := range 512 {
		if _, err := f.server.Lib.CreateCanvas(t.Context(), fmt.Sprintf("Board %03d", i), nil); err != nil {
			t.Fatal(err)
		}
	}
	// Deny the service all file access and hold the structural lock. A
	// successful request must use only the disposable index.
	boards := f.server.Lib.Boards
	root := boards.Root
	boards.Root = root + "/does-not-exist"
	boards.Entities.Lock()
	defer func() { boards.Entities.Unlock(); boards.Root = root }()
	var durations []time.Duration
	for range 21 {
		start := time.Now()
		results := f.call("GET", "/api/canvases?limit=25", f.server.Token, nil, 200).([]any)
		durations = append(durations, time.Since(start))
		if len(results) != 25 {
			t.Fatal(len(results))
		}
	}
	last := f.call("GET", "/api/canvases?limit=25&offset=510&q=bOaRd", f.server.Token, nil, 200).([]any)
	if len(last) != 2 {
		t.Fatalf("last page has %d rows", len(last))
	}
	slices.Sort(durations)
	t.Logf("GET /api/canvases?limit=25 (512 notebooks, 21 samples, including decode) p50=%v p95=%v", durations[10], durations[19])
}

func TestCanvasIndexRecovery(t *testing.T) {
	f := newAppFixture(t)
	boards := f.server.Lib.Boards
	ctx := t.Context()
	c, err := boards.CreateCanvas(ctx, "Recovery", []string{"math"})
	if err != nil {
		t.Fatal(err)
	}
	if _, err = f.server.St.DB.Exec("DELETE FROM canvas_summary"); err != nil {
		t.Fatal(err)
	}
	if err = boards.ReconcileSummaries(ctx, false, nil); err != nil {
		t.Fatal(err)
	}
	check := func() {
		t.Helper()
		items, err := boards.ListCanvases(ctx, "math", "recovery", 1)
		if err != nil || len(items) != 1 || items[0].ID != c.ID || items[0].CardCount != 0 {
			t.Fatal(items, err)
		}
	}
	check()
	if _, err = f.server.St.DB.Exec("UPDATE canvas_summary SET card_count=77"); err != nil {
		t.Fatal(err)
	}
	if err = boards.ReconcileSummaries(ctx, true, nil); err != nil {
		t.Fatal(err)
	}
	check()
}

func TestCanvasReadOnlyPreviewScope(t *testing.T) {
	f := newAppFixture(t)
	v, err := f.server.Lib.CreateCanvas(t.Context(), "Preview", nil)
	if err != nil {
		t.Fatal(err)
	}
	layout := map[string]any{"mode": "flow", "items": []map[string]any{{"id": "one", "w": 540, "h": 480}}}
	data := t.TempDir()
	f.server.Data = &datasync.Service{Roots: datasync.Roots{Data: data, Library: f.server.Lib.Boards.Root}}
	f.server.Data.DeviceID() // Persist a clean sync configuration before the preview.
	checkPending := func(want bool) {
		t.Helper()
		b, err := os.ReadFile(filepath.Join(data, "sync.json"))
		if err != nil {
			t.Fatal(err)
		}
		var config struct {
			Pending bool `json:"pending_save"`
		}
		if err = json.Unmarshal(b, &config); err != nil || config.Pending != want {
			t.Fatalf("pending_save = %v, want %v, err = %v", config.Pending, want, err)
		}
	}
	f.call("POST", "/api/canvases/not-present/layout", f.server.Token, layout, 404)
	f.call("GET", "/api/canvases/not-present/reference", f.server.Token, nil, 404)
	f.call("POST", "/api/canvases/"+v.ID+"/layout", f.server.Token, layout, 200)
	checkPending(false)
	f.call("POST", "/api/canvases", f.server.Token, map[string]any{"title": "Actual write"}, 200)
	checkPending(true)
}
