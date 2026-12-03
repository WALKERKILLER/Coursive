package server

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"

	"github.com/walkerkiller/coursive/daemon/internal/library"
	"github.com/walkerkiller/coursive/daemon/internal/store"
)

func TestCourseReviewRequiresConsentAndPreservesDecisions(t *testing.T) {
	s := folderIntegratedServer(t, t.TempDir())
	s.ScheduledToken = "review-fixture"
	h := s.Handler()
	ctx := t.Context()
	for _, id := range []string{"pilot", "other"} {
		if err := s.St.UpsertCourse(ctx, store.Course{ID: id, Title: id}); err != nil {
			t.Fatal(err)
		}
	}
	if err := s.St.UpsertLectures(ctx, []store.Lecture{{ID: "one", CourseID: "pilot"}, {ID: "foreign", CourseID: "other"}}); err != nil {
		t.Fatal(err)
	}
	path := "/api/courses/pilot/review-drafts"
	request := func(method, route string, value any, token string, want int) map[string]any {
		t.Helper()
		b, err := json.Marshal(value)
		if err != nil {
			t.Fatal(err)
		}
		req := httptest.NewRequest(method, route, bytes.NewReader(b))
		req.Header.Set("Authorization", "Bearer "+token)
		w := httptest.NewRecorder()
		h.ServeHTTP(w, req)
		var out map[string]any
		if w.Code != want || json.Unmarshal(w.Body.Bytes(), &out) != nil {
			t.Errorf("%s %s = %d, want %d: %s", method, route, w.Code, want, w.Body.String())
		}
		return out
	}
	target := func() string { return request("GET", path, nil, s.ScheduledToken, 200)["canvas_id"].(string) }
	if got := target(); got != "lec:one" {
		t.Fatal(got)
	}
	book, err := s.Lib.CreateCanvas(ctx, "Old notebook", []string{"pilot"}, "")
	if err != nil {
		t.Fatal(err)
	}
	// Schema 1 used course_id alone.
	putFolderIntegration(t, s.Lib.Root, "notebooks/"+strings.TrimPrefix(book.ID, "nb:")+"/notebook.json", fmt.Sprintf(`{"schema_version":1,"id":%q,"title":"Legacy","course_id":"pilot"}`, strings.TrimPrefix(book.ID, "nb:")))
	canvas := book.ID
	if got := target(); got != canvas {
		t.Fatal(got)
	}
	shared, err := s.Lib.CreateCanvas(ctx, "Both", []string{"pilot", "other"}, "")
	if err != nil {
		t.Fatal(err)
	}
	if got := target(); got != "" {
		t.Fatal("ambiguous target", got)
	}
	q := library.CourseReviewRequest{CanvasID: canvas, SessionID: "s1", TurnID: "u1", Text: "Why do caches work?"}
	submit := func(q library.CourseReviewRequest, status int) map[string]any {
		return request("POST", path, q, s.ScheduledToken, status)
	}
	putFolderIntegration(t, s.Data.Roots.Data, "agent/sessions-meta.json", `{"s1":{"kind":"course","course_id":"pilot"},"global":{"kind":"chat"}}`)
	settings := func(auto, learn bool) {
		putFolderIntegration(t, s.Data.Roots.Data, "agent/bot/bot.json", fmt.Sprintf(`{"memory":{"auto":%t,"learn_from_courses":%t}}`, auto, learn))
	}
	settings(true, false)
	submit(q, 403)
	settings(false, true)
	submit(q, 403)
	settings(true, true)
	wrong := q
	wrong.SessionID = "global"
	submit(wrong, 403)
	wrong = q
	wrong.CanvasID = "lec:foreign"
	submit(wrong, 400)
	wrong.CanvasID = shared.ID
	submit(wrong, 400)
	wrong = q
	wrong.Text = "Open [this](file:///private/example)"
	submit(wrong, 400)
	request("POST", path, map[string]string{"operations": "overwrite"}, s.ScheduledToken, 400)
	readDoc := func() []byte {
		b, err := os.ReadFile(filepath.Join(s.Lib.Root, "notebooks", strings.TrimPrefix(book.ID, "nb:"), "study-canvas.json"))
		if err != nil {
			t.Fatal(err)
		}
		return b
	}
	before := readDoc()
	var wg sync.WaitGroup
	ids := make(chan string, 6)
	for i := 0; i < 6; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			r := submit(q, 200)
			if len(r) != 3 {
				t.Errorf("unexpected receipt %v", r)
			}
			ids <- fmt.Sprint(r["draft_id"])
		}()
	}
	wg.Wait()
	close(ids)
	id := <-ids
	if len(id) != 32 {
		t.Fatal("invalid draft ID", id)
	}
	for next := range ids {
		if next != id {
			t.Fatal("duplicate", id, next)
		}
	}
	if !bytes.Equal(before, readDoc()) {
		t.Fatal("staging changed the document")
	}
	base := "/api/canvases/" + canvas + "/drafts/"
	request("POST", base+id+"/reject", map[string]any{}, s.Token, 200)
	if r := submit(q, 200); r["draft_id"] != id || r["status"] != "rejected" {
		t.Fatal(r)
	}
	if !bytes.Equal(before, readDoc()) {
		t.Fatal("rejection changed the document")
	}
	q.TurnID = "u2"
	id = submit(q, 200)["draft_id"].(string)
	request("POST", base+id+"/apply", map[string]any{}, s.ScheduledToken, 403)
	request("POST", base+id+"/apply", map[string]any{}, s.Token, 200)
	d, err := s.Lib.CanvasDocument(ctx, canvas, nil)
	if err != nil {
		t.Fatal(err)
	}
	if len(d.Objects) != 1 || d.Objects[0].Text != q.Text {
		t.Fatal(d.Objects)
	}
	d.Objects[0].Text = "My edit after accepting"
	if _, err := s.Lib.CanvasDocument(ctx, canvas, &d); err != nil {
		t.Fatal(err)
	}
	after := readDoc()
	if r := submit(q, 200); r["status"] != "applied" || r["draft_id"] != id {
		t.Fatal(r)
	}
	if !bytes.Equal(after, readDoc()) {
		t.Fatal("retry overwrote later edits")
	}
	q.Text = "different question"
	submit(q, 409)
	pending, err := s.Lib.ListDrafts(ctx, canvas)
	if err != nil || len(pending) != 0 {
		t.Fatal(pending, err)
	}
}
