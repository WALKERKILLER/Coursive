package server

import (
	"bytes"
	"context"
	"encoding/json"
	"github.com/walkerkiller/coursive/daemon/internal/agent"
	"github.com/walkerkiller/coursive/daemon/internal/events"
	"github.com/walkerkiller/coursive/daemon/internal/library"
	"github.com/walkerkiller/coursive/daemon/internal/store"
	"image"
	"image/png"
	"mime/multipart"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestSnapshotMultipartAndCourseEvidenceHTTP(t *testing.T) {
	ctx := context.Background()
	root := t.TempDir()
	st, e := store.Open(filepath.Join(root, "library.db"))
	if e != nil {
		t.Fatal(e)
	}
	defer st.Close()
	_ = st.UpsertCourse(ctx, store.Course{ID: "course", Title: "test"})
	_ = st.UpsertLectures(ctx, []store.Lecture{{ID: "one", CourseID: "course", Title: "one"}, {ID: "two", CourseID: "course", Title: "two"}})
	lib, e := library.Open(root, st)
	if e != nil {
		t.Fatal(e)
	}
	_, _, _, _ = lib.EnsureLecture(ctx, "one")
	_, _, _, _ = lib.EnsureLecture(ctx, "two")
	s := &Server{Token: "fixture", St: st, Lib: lib, Bus: events.New(), Agent: &agent.Supervisor{}}
	handler := s.Handler()
	call := func(method, path, kind string, body []byte) *httptest.ResponseRecorder {
		r := httptest.NewRequest(method, path, bytes.NewReader(body))
		r.Header.Set("Authorization", "Bearer fixture")
		r.Header.Set("Content-Type", kind)
		w := httptest.NewRecorder()
		handler.ServeHTTP(w, r)
		return w
	}
	var pixels, body bytes.Buffer
	_ = png.Encode(&pixels, image.NewNRGBA(image.Rect(0, 0, 12, 9)))
	form := multipart.NewWriter(&body)
	part, _ := form.CreateFormFile("image", "selection.png")
	_, _ = part.Write(pixels.Bytes())
	_ = form.WriteField("selection", `{"bounds":[0,0,12,9],"sources":[{"workspace_id":"lec:one"}]}`)
	_ = form.Close()
	t.Run("notebook evidence requires its canonical owner", func(t *testing.T) {
		book, err := lib.CreateCanvas(ctx, "Evidence", nil, "")
		if err != nil {
			t.Fatal(err)
		}
		raw := strings.TrimPrefix(book.ID, "nb:")
		for _, route := range []string{"context", "attachments"} {
			kind, payload := "application/json", []byte(`{"revision":0}`)
			if route == "attachments" {
				kind = form.FormDataContentType()
				payload = bytes.Replace(body.Bytes(), []byte("lec:one"), []byte(book.ID), 1)
			}
			if got := call("POST", "/api/canvases/"+raw+"/"+route, kind, payload); got.Code != 400 {
				t.Errorf("bare notebook owner on %s: %d", route, got.Code)
			}
			if route == "attachments" {
				folder := filepath.Join(root, "notebooks", raw, "study-assets", "attachments")
				if _, err := os.Stat(folder); !os.IsNotExist(err) {
					t.Errorf("rejected upload created an attachment folder: %v", err)
				}
			}
			if got := call("POST", "/api/canvases/"+book.ID+"/"+route, kind, payload); got.Code != 200 {
				t.Errorf("canonical notebook owner on %s: %d %s", route, got.Code, got.Body.String())
			}
		}
	})
	base := "/api/canvases/lec:one"
	w := call("POST", base+"/attachments", form.FormDataContentType(), body.Bytes())
	if w.Code != 200 {
		t.Fatal(w.Code, w.Body.String())
	}
	var a library.StudyAttachment
	if e = json.Unmarshal(w.Body.Bytes(), &a); e != nil {
		t.Fatal(e)
	}
	foreign := bytes.Replace(body.Bytes(), []byte(`"workspace_id":"lec:one"`), []byte(`"workspace_id":"lec:two"`), 1)
	if got := call("POST", base+"/attachments", form.FormDataContentType(), foreign); got.Code != 400 {
		t.Fatalf("foreign anchor on upload: %d", got.Code)
	}
	w = call("GET", base+"/attachments/"+a.ID+"/image", "", nil)
	if w.Code != 200 || !bytes.Equal(w.Body.Bytes(), pixels.Bytes()) || w.Header().Get("Content-Type") != "image/png" || w.Header().Get("ETag") != `"`+a.SHA256+`"` {
		t.Fatalf("attachment: %d", w.Code)
	}
	if w = call("GET", "/api/canvases/lec:two/attachments/"+a.ID+"/image", "", nil); w.Code == 200 {
		t.Fatal("snapshot leaked to another lecture")
	}
	other, _ := st.Lecture(ctx, "two")
	rel := other.Dir + "/evidence.txt"
	_ = os.WriteFile(lib.Abs(rel), []byte("真实跨课次来源 😀"), 0600)
	source := func(endpoint string, query []byte) *httptest.ResponseRecorder {
		return call("POST", base+endpoint, "application/json", query)
	}
	w = source("/sources/search", []byte(`{"query":"跨课次"}`))
	if w.Code != 200 {
		t.Fatal(w.Body.String())
	}
	var hits []library.StudyCourseSource
	_ = json.Unmarshal(w.Body.Bytes(), &hits)
	if len(hits) != 1 || hits[0].LectureID != "two" {
		t.Fatal(hits)
	}
	query, _ := json.Marshal(library.StudySourceRead{Source: hits[0], Limit: 12000})
	w = source("/sources/read", query)
	if w.Code != 200 {
		t.Fatal(w.Body.String())
	}
	var evidence library.StudyCourseSource
	_ = json.Unmarshal(w.Body.Bytes(), &evidence)
	query, _ = json.Marshal(library.StudySourceRead{Source: evidence})
	w = source("/sources/resolve", query)
	if w.Code != 200 {
		t.Fatal(w.Code, w.Body.String())
	}
	material, err := json.Marshal(map[string]string{"path": rel})
	if err != nil {
		t.Fatal(err)
	}
	w = call("POST", base+"/material", "application/json", material)
	var imported library.StudyImport
	if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &imported) != nil || len(imported.Objects) != 1 {
		t.Fatalf("%s material import: %d %s", base, w.Code, w.Body)
	}
	card := imported.Objects[0]
	if card.Text != evidence.Text || card.OriginalPath != rel || card.SourceLectureID != "two" {
		t.Fatalf("%s returned wrong material: %+v", base, card)
	}
	_ = os.WriteFile(lib.Abs(rel), []byte("changed"), 0600)
	w = source("/sources/resolve", query)
	if w.Code != 409 {
		t.Fatal("changed source", w.Code, w.Body.String())
	}
}
