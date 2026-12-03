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

	"github.com/walkerkiller/coursive/daemon/internal/agent"
	"github.com/walkerkiller/coursive/daemon/internal/events"
	"github.com/walkerkiller/coursive/daemon/internal/library"
	"github.com/walkerkiller/coursive/daemon/internal/sources"
	"github.com/walkerkiller/coursive/daemon/internal/store"
)

// Exercise the authenticated, registered API and embedded request JSON shape;
// persistence and source preservation have their primary evidence in library.
func TestLibraryReviewRoutes(t *testing.T) {
	ctx := context.Background()
	root := t.TempDir()
	st, e := store.Open(filepath.Join(root, "library.db"))
	if e != nil {
		t.Fatal(e)
	}
	defer st.Close()
	st.UpsertCourse(ctx, store.Course{ID: "c", Title: "操作系统"})
	st.UpsertLectures(ctx, []store.Lecture{{ID: "l", CourseID: "c", Title: "首课"}})
	lib, e := library.Open(root, st)
	if e != nil {
		t.Fatal(e)
	}
	segs := []store.Segment{{Idx: 0, StartMs: 0, EndMs: 1000, Text: "页表缓冲"}}
	lib.SaveTranscript(ctx, "l", segs, "local")
	s := &Server{Token: "test", St: st, Lib: lib, Bus: events.New(), Agent: &agent.Supervisor{}}
	h := s.Handler()
	call := func(method, p, body, token string) *httptest.ResponseRecorder {
		t.Helper()
		r := httptest.NewRequest(method, p, strings.NewReader(body))
		r.Header.Set("Authorization", "Bearer "+token)
		w := httptest.NewRecorder()
		h.ServeHTTP(w, r)
		return w
	}
	if w := call("GET", "/api/library/catalog", "", "wrong"); w.Code != http.StatusUnauthorized {
		t.Fatal(w.Code)
	}
	if w := call("GET", "/api/library/catalog", "", "test"); w.Code != 200 || !strings.Contains(w.Body.String(), `"category":"transcript"`) {
		t.Fatal(w.Code, w.Body.String())
	}
	const archive = "/api/lectures/l/transcript-review"
	if w := call("GET", archive, "", "wrong"); w.Code != http.StatusUnauthorized {
		t.Fatal(w.Code)
	}
	w := call("GET", archive, "", "test")
	var result library.TranscriptReview
	if err := json.Unmarshal(w.Body.Bytes(), &result); w.Code != http.StatusOK || err != nil || result.State != "none" || result.Fingerprint == "" {
		t.Fatal(w.Code, result, err)
	}
	for _, method := range []string{"PUT", "PATCH"} {
		if w := call(method, archive, "{}", "test"); w.Code != http.StatusMethodNotAllowed {
			t.Fatal(method, w.Code, w.Body.String())
		}
	}
	if w := call("GET", archive+"/context", "", "test"); w.Code != http.StatusNotFound {
		t.Fatal(w.Code, w.Body.String())
	}
}

func TestExpiredCampusLoginStillServesAuthenticatedLocalVideo(t *testing.T) {
	ctx := context.Background()
	root := t.TempDir()
	st, e := store.Open(filepath.Join(root, "library.db"))
	if e != nil {
		t.Fatal(e)
	}
	defer st.Close()
	st.UpsertCourse(ctx, store.Course{ID: "c", Title: "操作系统"})
	st.UpsertLectures(ctx, []store.Lecture{{ID: "l", CourseID: "c", Title: "首课", DurationS: 100}})
	lib, e := library.Open(root, st)
	if e != nil {
		t.Fatal(e)
	}
	_, lec, _, e := lib.EnsureLecture(ctx, "l")
	if e != nil {
		t.Fatal(e)
	}
	rel := lec.Dir + "/video.mp4"
	os.WriteFile(lib.Abs(rel), []byte("0123456789"), 0600)
	st.PutAsset(ctx, store.Asset{LectureID: "l", Kind: "video", Path: rel, Bytes: 10})
	s := &Server{Token: "test", St: st, Lib: lib, Sources: &sources.Registry{}, Bus: events.New(), Agent: &agent.Supervisor{}}
	h := s.Handler()
	archived := lib.Abs(lec.Dir + "/study-canvas.json")
	const originalBoard = `{"objects":{"old-card":{"title":"Lecture"}},"strokes":[{"id":"old-handwriting"}],"version":9}`
	if e := os.WriteFile(archived, []byte(originalBoard), 0600); e != nil {
		t.Fatal(e)
	}
	for _, tc := range []struct {
		token  string
		status int
	}{{"wrong", 401}, {"test", 422}} {
		req := httptest.NewRequest("GET", "/api/canvases/lec:l/document", nil)
		req.Header.Set("Authorization", "Bearer "+tc.token)
		resp := httptest.NewRecorder()
		h.ServeHTTP(resp, req)
		if resp.Code != tc.status {
			t.Fatalf("opening archived board returned %d, want %d", resp.Code, tc.status)
		}
	}
	t.Cleanup(func() {
		got, err := os.ReadFile(archived)
		if err != nil || string(got) != originalBoard {
			t.Fatalf("recording playback changed old canvas: %v", err)
		}
	})
	r := httptest.NewRequest("GET", "/api/lectures/l/media", nil)
	r.Header.Set("Authorization", "Bearer test")
	w := httptest.NewRecorder()
	h.ServeHTTP(w, r)
	if w.Code != 200 {
		t.Fatal(w.Code, w.Body.String())
	}
	var out struct {
		Streams []playStream `json:"streams"`
	}
	json.Unmarshal(w.Body.Bytes(), &out)
	if len(out.Streams) != 1 || !strings.Contains(out.Streams[0].URL, "/files/") || strings.Contains(w.Body.String(), root) {
		t.Fatal("missing bounded local playback", w.Body.String())
	}
	r = httptest.NewRequest("GET", out.Streams[0].URL, nil)
	r.Header.Set("Range", "bytes=2-5")
	w = httptest.NewRecorder()
	h.ServeHTTP(w, r)
	if w.Code != 206 || w.Body.String() != "2345" {
		t.Fatal("local seek failed", w.Code, w.Body.String())
	}
	r = httptest.NewRequest("GET", strings.Split(out.Streams[0].URL, "?")[0], nil)
	w = httptest.NewRecorder()
	h.ServeHTTP(w, r)
	if w.Code != 401 {
		t.Fatal("unauthenticated media readable", w.Code)
	}
}
