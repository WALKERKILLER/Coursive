package server

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http/httptest"
	"path/filepath"
	"testing"

	"github.com/walkerkiller/coursive/daemon/internal/agent"
	"github.com/walkerkiller/coursive/daemon/internal/events"
	"github.com/walkerkiller/coursive/daemon/internal/library"
	"github.com/walkerkiller/coursive/daemon/internal/store"
)

func TestCanvasRoutesShareOneDocumentAndConflictBoundary(t *testing.T) {
	root := t.TempDir()
	st, err := store.Open(filepath.Join(root, "library.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	if err = st.UpsertCourse(context.Background(), store.Course{ID: "A", Title: "A"}); err != nil {
		t.Fatal(err)
	}
	if err = st.UpsertLectures(context.Background(), []store.Lecture{{ID: "lesson", CourseID: "A", Title: "reading"}}); err != nil {
		t.Fatal(err)
	}
	lib, err := library.Open(root, st)
	if err != nil {
		t.Fatal(err)
	}
	h := (&Server{Token: "fixture", St: st, Lib: lib, Bus: events.New(), Agent: &agent.Supervisor{}}).Handler()
	call := func(method, path string, body any, want int, out any) {
		t.Helper()
		b, _ := json.Marshal(body)
		r := httptest.NewRequest(method, path, bytes.NewReader(b))
		r.Header.Set("Authorization", "Bearer fixture")
		w := httptest.NewRecorder()
		h.ServeHTTP(w, r)
		if w.Code != want {
			t.Fatalf("%s %s: %d %s", method, path, w.Code, w.Body.String())
		}
		if out != nil {
			if err := json.Unmarshal(w.Body.Bytes(), out); err != nil {
				t.Fatal(err)
			}
		}
	}
	for _, lecture := range []string{"", "lesson"} {
		var created library.CanvasSummary
		call("POST", "/api/canvases", map[string]any{"lecture_id": lecture, "pack_ids": []string{"A"}}, 200, &created)
		base := "/api/canvases/" + created.ID
		old := "/api/lectures/" + lecture + "/study-canvas"
		if lecture == "" {
			old = "/api/notebooks/" + created.ID[3:] + "/canvas"
		}
		call("GET", old, nil, 404, nil)
		call("PUT", old, nil, 404, nil)
		var d library.StudyDocument
		call("GET", base+"/document", nil, 200, &d)
		d.Strokes = append(d.Strokes, library.StudyStroke{ID: "human", Layer: "main", Tool: "pen", Width: 2, Points: [][3]float64{{7, 12, .5}}})
		note, err := lib.SaveNote(context.Background(), store.Note{Title: "Fixture", Body: "source", LectureID: "lesson"})
		if err != nil {
			t.Fatal(err)
		}
		d.Objects = append(d.Objects, library.StudyObject{ID: "linked", Type: "markdown", Layer: "main", W: 300, H: 200, NoteID: note.ID})
		call("PUT", base+"/document", d, 200, nil)
		cardPath := base + "/cards/linked/note"
		var current map[string]string
		call("GET", cardPath, nil, 200, &current)
		if current["id"] != note.ID || current["body"] != "source" {
			t.Fatal(current)
		}
		edit := map[string]string{"note_id": note.ID, "base_body": "source", "body": ""}
		call("PUT", cardPath, edit, 200, &current)
		call("PUT", cardPath, edit, 409, nil)
		current = nil
		call("GET", cardPath, nil, 200, &current)
		if body, ok := current["body"]; !ok || body != "" {
			t.Fatal(current)
		}
		call("GET", base+"/cards/missing/note", nil, 404, nil)
		call("PUT", base+"/document", d, 409, nil)
		call("GET", base+"/document", nil, 200, &d)
		if len(d.Strokes) != 1 || d.Strokes[0].Points[0][0] != 7 {
			t.Fatal(d.Strokes)
		}
		call("PUT", base+"/viewport", map[string]any{"camera": map[string]any{"x": 84, "y": 31, "z": 1}}, 200, nil)
		call("PUT", base+"/document", d, 200, nil)
		call("PUT", base+"/document", d, 409, nil)
		var view library.CanvasViewport
		call("GET", base+"/viewport", nil, 200, &view)
		if view.Camera.X != 84 {
			t.Fatal(view)
		}
		call("PATCH", base, map[string]any{"title": "review"}, 200, nil)
	}
	var list []library.CanvasSummary
	call("GET", "/api/canvases?pack_id=A&q=review", nil, 200, &list)
	if len(list) != 2 {
		t.Fatal(list)
	}
}
