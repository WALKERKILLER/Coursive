package server

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"reflect"
	"testing"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/agent"
	"github.com/walkerkiller/coursive/daemon/internal/events"
	"github.com/walkerkiller/coursive/daemon/internal/library"
	"github.com/walkerkiller/coursive/daemon/internal/store"
)

func TestArchivedNotebookThroughAuthenticatedCanvasAPI(t *testing.T) {
	const catalog = "/api/canvases"
	const id = "nb:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
	const dir = "notebooks/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
	const draftID = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
	root := t.TempDir()
	ctx := context.Background()
	check := func(err error) {
		t.Helper()
		if err != nil {
			t.Fatal(err)
		}
	}
	read := func(path string) []byte {
		t.Helper()
		b, err := os.ReadFile(path)
		check(err)
		return b
	}
	fixture := func(name string) []byte { t.Helper(); return read(filepath.Join("testdata", "canvas-library", name)) }
	put := func(rel string, b []byte) {
		t.Helper()
		full := filepath.Join(root, rel)
		check(os.MkdirAll(filepath.Dir(full), 0700))
		check(os.WriteFile(full, b, 0600))
	}
	encode := func(v any) []byte {
		t.Helper()
		b, err := json.Marshal(v)
		check(err)
		return b
	}
	hash := func(b []byte) string { return fmt.Sprintf("%x", sha256.Sum256(b)) }
	part := func(name string, raw []byte) string {
		digest := hash(raw)
		put(dir+"/study-parts/"+name+"/"+digest+".json", raw)
		return digest
	}
	var seed struct {
		Notebook, Board, Ink json.RawMessage
		Cards                []json.RawMessage
		Note                 store.Note
		Draft                map[string]any
	}
	check(json.Unmarshal(fixture("library.json"), &seed))
	st, err := store.Open(filepath.Join(root, "library.db"))
	check(err)
	defer st.Close()
	check(st.UpsertCourse(ctx, store.Course{ID: "pack", Title: "Pack"}))
	check(st.SetCourseDir(ctx, "pack", "courses/pack"))
	check(st.UpsertLectures(ctx, []store.Lecture{{ID: "lecture", CourseID: "pack", Title: "Lecture"}}))
	check(st.SetLectureDir(ctx, "lecture", "courses/pack/lecture"))
	lib, err := library.Open(root, st)
	check(err)
	_, err = lib.SaveNote(ctx, seed.Note)
	check(err)
	video, poster := fixture("clip.mp4"), fixture("cover.png")
	const original = "courses/pack/lecture/clip.mp4"
	put(original, video)
	put(dir+"/study-assets/cover.png", poster)
	put(dir+"/notebook.json", seed.Notebook)
	parts := map[string]string{"board/state": part("board/state", seed.Board)}
	var order []string
	for _, raw := range seed.Cards {
		var card struct{ Value library.StudyObject }
		check(json.Unmarshal(raw, &card))
		key := "cards/" + hash([]byte(card.Value.ID))
		parts[key] = part(key, raw)
		order = append(order, card.Value.ID)
	}
	key := "ink/" + hash([]byte("group"))
	parts[key] = part(key, seed.Ink)
	parts["orders/cards"] = part("orders/cards", encode(order))
	parts["orders/ink"] = part("orders/ink", []byte(`{"schemaVersion":1,"ids":["hand"]}`))
	head := part("changes", encode(map[string]any{"schemaVersion": 1, "parents": []string{}, "parts": parts}))
	seed.Draft["base"] = head
	put(dir+"/study-drafts/"+draftID+".json", encode(seed.Draft))
	h := (&Server{Token: "fixture", Lib: lib, St: st, Bus: events.New(), Agent: &agent.Supervisor{}}).Handler()
	request := func(method, path string, body any, headers http.Header, want int) *httptest.ResponseRecorder {
		t.Helper()
		var payload []byte
		if body != nil {
			payload = encode(body)
		}
		r := httptest.NewRequest(method, path, bytes.NewReader(payload))
		if headers != nil {
			r.Header = headers.Clone()
		} else {
			r.Header.Set("Authorization", "Bearer fixture")
		}
		w := httptest.NewRecorder()
		h.ServeHTTP(w, r)
		if w.Code != want {
			t.Fatalf("%s %s: got %d want %d: %s", method, path, w.Code, want, w.Body)
		}
		return w
	}
	get := func(path string, v any) {
		t.Helper()
		check(json.Unmarshal(request("GET", path, nil, nil, 200).Body.Bytes(), v))
	}
	base := catalog + "/" + id
	var list []library.CanvasSummary
	get(catalog, &list)
	if len(list) != 1 || list[0].ID != id || list[0].PendingDrafts != 1 || list[0].CardCount != 2 {
		t.Fatal(list)
	}
	var doc library.StudyDocument
	get(base+"/document", &doc)
	if doc.BaseHash != head || doc.Revision != 8 || doc.Objects[0].Text != "" || doc.Objects[0].DocumentID != seed.Note.ID {
		t.Fatal(doc)
	}
	// Replay the same wire exchanges observed by both client adapter tests.
	var exchanges []struct {
		Method, Path   string
		Body, Response any
		Status         int
	}
	check(json.Unmarshal(fixture("http.json"), &exchanges))
	for _, step := range exchanges {
		w := request(step.Method, step.Path, step.Body, nil, step.Status)
		var got any
		check(json.Unmarshal(w.Body.Bytes(), &got))
		if !reflect.DeepEqual(got, step.Response) {
			t.Fatalf("%s %s: got %v, want %v", step.Method, step.Path, got, step.Response)
		}
	}
	path := filepath.Join(root, dir, "study-canvas.json")
	if _, err := os.Stat(path); !os.IsNotExist(err) {
		t.Fatal("opening split data created a document", err)
	}
	doc.Objects[1].Title = "Reviewed clip"
	request("PUT", base+"/document", doc, nil, 200)
	request("PUT", base+"/document", doc, nil, 409)
	var saved library.StudyDocument
	get("/api/notebooks/"+id[3:]+"/canvas", &saved)
	if saved.Revision != 9 || !reflect.DeepEqual(saved.Strokes, doc.Strokes) || !reflect.DeepEqual(saved.Objects, doc.Objects) {
		t.Fatal(saved)
	}
	var drafts []library.CanvasDraft
	get(base+"/drafts", &drafts)
	if len(drafts) != 1 || drafts[0].ID != draftID || drafts[0].Operations[0].Card.ID != "extra" || drafts[0].Status != "pending" {
		t.Fatal(drafts)
	}
	var memory library.StudyMemory
	get(base+"/memory", &memory)
	if memory.CanvasID != id || memory.SourceExcerpts["reading"] != seed.Note.Body {
		t.Fatal(memory)
	}
	var hits []store.UnifiedHit
	get("/api/unified-search?canvas_id="+url.QueryEscape(id)+"&q="+seed.Note.Body, &hits)
	found := false
	for _, hit := range hits {
		if hit.CanvasID == id && hit.CardID == "reading" {
			found = true
		}
	}
	if !found {
		t.Fatalf("missing card hit: %+v", hits)
	}
	content := base + "/media-file/clip"
	ranged := http.Header{"Range": []string{"bytes=7-29"}}
	request("GET", content, nil, ranged, 401)
	w := request("GET", content+"?token=fixture", nil, ranged, 206)
	if !bytes.Equal(w.Body.Bytes(), video[7:30]) || w.Header().Get("Content-Range") != fmt.Sprintf("bytes 7-29/%d", len(video)) || w.Header().Get("Content-Type") != "video/mp4" {
		t.Fatalf("media response: %v", w.Header())
	}
	if !bytes.Equal(request("GET", content, nil, nil, 200).Body.Bytes(), video) || !bytes.Equal(request("GET", "/files/"+dir+"/study-assets/cover.png", nil, nil, 200).Body.Bytes(), poster) {
		t.Fatal("video/poster mismatch")
	}
	t.Run("decode five frames over the authenticated media route", func(t *testing.T) {
		probe, err := exec.LookPath("ffprobe")
		if err != nil {
			t.Skip("ffprobe unavailable")
		}
		server := httptest.NewServer(h)
		defer server.Close()
		ctx, cancel := context.WithTimeout(ctx, 10*time.Second)
		defer cancel()
		out, err := exec.CommandContext(ctx, probe, "-v", "error", "-select_streams", "v:0",
			"-count_frames", "-show_entries", "stream=codec_name,nb_read_frames",
			"-of", "csv=p=0", server.URL+content+"?token=fixture").CombinedOutput()
		if err != nil || string(bytes.TrimSpace(out)) != "h264,5" {
			t.Fatalf("probe: %s %v", out, err)
		}
	})
	request("GET", "/api/canvases/lec:lecture/media-file/clip", nil, nil, 404)
	request("GET", base+"/media-file/reading", nil, nil, 404)
	// A lecture canvas can mount a second pack and save a reference to its video.
	check(st.UpsertCourse(ctx, store.Course{ID: "secondary", Title: "Secondary"}))
	check(st.UpsertLectures(ctx, []store.Lecture{{ID: "other", CourseID: "secondary", Title: "Other"}}))
	const second = "/api/canvases/lec:other"
	request("POST", catalog, map[string]any{"lecture_id": "other", "title": "Other desk", "pack_ids": []string{"secondary", "pack"}}, nil, 200)
	var lesson library.StudyDocument
	get(second+"/document", &lesson)
	clip := saved.Objects[1]
	clip.Source = ""
	lesson.Objects = append(lesson.Objects, clip)
	request("PUT", second+"/document", lesson, nil, 200)
	if w := request("GET", second+"/media-file/clip", nil, nil, 200); !bytes.Equal(w.Body.Bytes(), video) {
		t.Fatal("mounted pack video differs")
	}
	request("PATCH", second, map[string]any{"pack_ids": []string{"secondary"}}, nil, 200)
	request("GET", second+"/media-file/clip", nil, nil, 404)
	request("DELETE", second, nil, nil, 200)
	request("PATCH", base, map[string]any{"last_opened_at": 12345, "pinned": true, "title": "Edited desk"}, nil, 200)
	get(catalog, &list)
	if len(list) != 1 || !list[0].Pinned || list[0].LastOpenedAt != 12345 || list[0].Title != "Edited desk" {
		t.Fatal(list)
	}
	// The fixture created a user folder earlier. Deleting its notebook must leave that folder intact.
	request("DELETE", base, nil, nil, 409)
	check(os.RemoveAll(filepath.Join(root, dir, "materials", "lectures")))
	request("DELETE", base, nil, nil, 200)
	get(catalog, &list)
	if len(list) != 0 {
		t.Fatal(list)
	}
	request("GET", base+"/document", nil, nil, 404)
	hits = nil
	get("/api/unified-search?q="+seed.Note.Body, &hits)
	for _, hit := range hits {
		if hit.CanvasID == id {
			t.Fatal("deleted canvas is indexed", hit)
		}
	}
	if _, err := os.Stat(filepath.Join(root, dir)); !os.IsNotExist(err) {
		t.Fatal("deleted notebook remains", err)
	}
	if !bytes.Equal(read(filepath.Join(root, original)), video) {
		t.Fatal("deleting notebook affected pack video")
	}
	n, err := st.Note(ctx, seed.Note.ID)
	check(err)
	if n.Body != seed.Note.Body {
		t.Fatal("deleting notebook affected source note")
	}
}
