package server

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/walkerkiller/coursive/daemon/internal/events"
	"github.com/walkerkiller/coursive/daemon/internal/library"
	"github.com/walkerkiller/coursive/daemon/internal/store"
)

func scheduleFixture(t *testing.T) (*Server, func(method, path, body string) *httptest.ResponseRecorder) {
	t.Helper()
	root := t.TempDir()
	st, err := store.Open(filepath.Join(root, "library.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { st.Close() })
	lib, err := library.Open(root, st)
	if err != nil {
		t.Fatal(err)
	}
	server := &Server{Token: "schedule-test", St: st, Lib: lib, Bus: events.New()}
	router := server.Handler()
	return server, func(method, path, body string) *httptest.ResponseRecorder {
		req := httptest.NewRequest(method, path, strings.NewReader(body))
		req.Header.Set("Authorization", "Bearer schedule-test")
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req)
		return w
	}
}

func TestScheduleAPIRollsBackWhenSnapshotCannotBeWritten(t *testing.T) {
	for _, method := range []string{http.MethodPost, http.MethodPatch, http.MethodDelete} {
		t.Run(method, func(t *testing.T) {
			s, call := scheduleFixture(t)
			ctx := context.Background()
			const endpoint = "/api/schedule"
			const entry = `{"title":"考试","due_date":"2026-12-05","kind":"exam"}`
			path, body := endpoint, entry
			var previous []store.ScheduleItem
			if method != http.MethodPost {
				w := call(http.MethodPost, endpoint, entry)
				var out struct{ Item store.ScheduleItem }
				if err := json.Unmarshal(w.Body.Bytes(), &out); w.Code != 200 || err != nil || out.Item.ID == "" {
					t.Fatalf("setup POST: %d %s", w.Code, w.Body.String())
				}
				path += "/" + out.Item.ID
				body = `{"done":true}`
				previous = []store.ScheduleItem{out.Item}
				if err := os.Remove(s.Lib.Abs("schedule.json")); err != nil {
					t.Fatal(err)
				}
			}
			if err := os.Mkdir(s.Lib.Abs("schedule.json"), 0700); err != nil {
				t.Fatal(err)
			}
			inbound, unsubscribe := s.Bus.Subscribe()
			defer unsubscribe()
			if w := call(method, path, body); w.Code < 400 {
				t.Errorf("reported success despite a blocked snapshot: %d %s", w.Code, w.Body.String())
			}
			current, err := s.St.Schedule(ctx, store.ScheduleQuery{})
			if err != nil || len(current) != len(previous) || (len(current) == 1 && current[0] != previous[0]) {
				t.Errorf("mutation leaked into the index: %+v, %v", current, err)
			}
			select {
			case event := <-inbound:
				t.Errorf("emitted an event for an uncommitted change: %s", event)
			default:
			}
		})
	}
}

func TestScheduleSnapshotKeepsItemsPastAPIReadLimit(t *testing.T) {
	s, call := scheduleFixture(t)
	// Populate the index in one statement. The real HTTP write still owns publication.
	_, err := s.St.DB.Exec(`WITH RECURSIVE seed(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM seed WHERE i<1000)
INSERT INTO schedule(id,title,due_date,created_at,updated_at) SELECT printf('item-%04d',i), '已有日程', '2026-12-01', 1, 1 FROM seed`)
	if err != nil {
		t.Fatal(err)
	}
	w := call(http.MethodPost, "/api/schedule", `{"title":"超过界面上限的日程","due_date":"2026-12-05"}`)
	var out struct{ Item store.ScheduleItem }
	if err := json.Unmarshal(w.Body.Bytes(), &out); w.Code != 200 || err != nil || out.Item.ID == "" {
		t.Fatalf("POST: %d %s", w.Code, w.Body.String())
	}
	visible, err := s.St.Schedule(context.Background(), store.ScheduleQuery{})
	if err != nil || len(visible) != 1000 {
		t.Fatalf("unexpected public list size: %d, %v", len(visible), err)
	}
	if _, err := s.St.DB.Exec("DELETE FROM schedule"); err != nil {
		t.Fatal(err)
	}
	n, err := s.Lib.Reindex(context.Background())
	if err != nil || n != 1001 {
		t.Errorf("reindex restored %d rows, want %d: %v", n, 1001, err)
	}
	restored, err := s.St.ScheduleItem(context.Background(), out.Item.ID)
	if err != nil || restored.Title != out.Item.Title {
		t.Fatalf("last schedule item not restored: %+v, %v", restored, err)
	}
}
