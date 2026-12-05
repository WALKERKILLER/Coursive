package server

import (
	"encoding/json"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/walkerkiller/coursive/daemon/internal/agent"
	"github.com/walkerkiller/coursive/daemon/internal/events"
	"github.com/walkerkiller/coursive/daemon/internal/library"
	"github.com/walkerkiller/coursive/daemon/internal/store"
)

func TestCanvasRouteContract(t *testing.T) {
	var fixture struct{ Shared, LectureOnly []string }
	raw, err := os.ReadFile("testdata/canvas-routes.json")
	if err != nil {
		t.Fatal(err)
	}
	if err = json.Unmarshal(raw, &fixture); err != nil {
		t.Fatal(err)
	}
	routes := map[string]bool{}
	new(Server).registerStudyCanvasRoutes(func(pattern string, _ canvasHTTPAction) {
		if routes[pattern] {
			t.Fatalf("duplicate %s", pattern)
		}
		routes[pattern] = true
	})
	check := func(method, pattern string) {
		t.Helper()
		key := method + " " + pattern
		if !routes[key] {
			t.Errorf("missing %s", key)
		}
		delete(routes, key)
	}
	for _, rows := range [][]string{fixture.Shared, fixture.LectureOnly} {
		for _, op := range rows {
			method, name, _ := strings.Cut(op, " ")
			check(method, "/api/canvases/{id}/"+name)
			suffix := "/" + name
			if name == "document" {
				suffix = ""
			}
			check(method, "/api/lectures/{id}/study-canvas"+suffix)
		}
	}
	for _, op := range fixture.Shared {
		method, name, _ := strings.Cut(op, " ")
		path := "/api/notebooks/{id}/canvas/" + name
		switch name {
		case "document":
			path = "/api/notebooks/{id}/canvas"
		case "assets", "pdf-page":
			path = "/api/notebooks/{id}/" + name
		}
		check(method, path)
	}
	if len(routes) != 0 {
		t.Fatal("undocumented registrations", routes)
	}
}

func TestCanvasAliasesShareDocumentAndKeepIdenticalRawIDsSeparate(t *testing.T) {
	ctx := t.Context()
	dir := t.TempDir()
	st, err := store.Open(filepath.Join(dir, "library.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { st.Close() })
	lib, err := library.Open(dir, st)
	if err != nil {
		t.Fatal(err)
	}
	nb, err := lib.CreateNotebook(ctx, "Notebook", "")
	if err != nil {
		t.Fatal(err)
	}
	if err := st.UpsertCourse(ctx, store.Course{ID: "c", Title: "Course"}); err != nil {
		t.Fatal(err)
	}
	if err := st.UpsertLectures(ctx, []store.Lecture{{ID: nb.ID, CourseID: "c", Title: "Lecture"}}); err != nil {
		t.Fatal(err)
	}
	h := (&Server{Token: "fixture", St: st, Lib: lib, Bus: events.New(), Agent: &agent.Supervisor{}}).Handler()
	call := func(method, path, body string, want int) []byte {
		t.Helper()
		req := httptest.NewRequest(method, path, strings.NewReader(body))
		req.Header.Set("Authorization", "Bearer fixture")
		w := httptest.NewRecorder()
		h.ServeHTTP(w, req)
		if w.Code != want {
			t.Fatalf("%s %s: %d: %s", method, path, w.Code, w.Body)
		}
		return w.Body.Bytes()
	}
	decode := func(b []byte) library.StudyDocument {
		t.Helper()
		var d library.StudyDocument
		if err := json.Unmarshal(b, &d); err != nil {
			t.Fatal(err)
		}
		return d
	}
	for _, tc := range []struct{ kind, legacy string }{
		{"nb", "/api/notebooks/" + nb.ID + "/canvas"},
		{"lec", "/api/lectures/" + nb.ID + "/study-canvas"},
	} {
		canonical := "/api/canvases/" + tc.kind + "%3A" + nb.ID + "/document"
		prev := decode(call("GET", tc.legacy, "", 200))
		before := decode(call("GET", canonical, "", 200))
		if before.BaseHash != prev.BaseHash || before.Revision != prev.Revision {
			t.Fatal("different revisions for aliases")
		}
		for _, obj := range before.Objects {
			if obj.ID == "contract-card" {
				t.Fatal("cross-canvas read", tc.kind)
			}
		}
		before.Objects = append(before.Objects, library.StudyObject{ID: "contract-card", Type: "text", Layer: "main", Title: tc.kind, W: 220, H: 100})
		payload, err := json.Marshal(before)
		if err != nil {
			t.Fatal(err)
		}
		saved := decode(call("PUT", canonical, string(payload), 200))
		seen := decode(call("GET", tc.legacy, "", 200))
		if saved.BaseHash != seen.BaseHash || seen.Objects[len(seen.Objects)-1].Title != tc.kind {
			t.Fatal("legacy read lost write", tc.kind)
		}
		call("PUT", tc.legacy, string(payload), 409)
		var short map[string]any
		if err := json.Unmarshal(call("GET", canonical+"?known="+url.QueryEscape(seen.BaseHash), "", 200), &short); err != nil || len(short) != 1 || short["base_hash"] != seen.BaseHash {
			t.Fatal("known revision", short, err)
		}
	}
	call("GET", "/api/canvases/no-kind/document", "", 400)
	call("POST", "/api/canvases/nb:"+nb.ID+"/sources/search", "{}", 404)
}
