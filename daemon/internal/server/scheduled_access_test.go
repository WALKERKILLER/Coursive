package server

import (
	"encoding/json"
	"fmt"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/walkerkiller/coursive/daemon/internal/library"
)

func TestScheduledCredentialCanStageButOnlyUserCanApply(t *testing.T) {
	s := folderIntegratedServer(t, t.TempDir())
	s.Data = nil
	s.ScheduledToken = "scheduled-fixture"
	h := s.Handler()
	request := func(token, method, path, body string, want int) string {
		t.Helper()
		r := httptest.NewRequest(method, path, strings.NewReader(body))
		r.Header.Set("Authorization", "Bearer "+token)
		w := httptest.NewRecorder()
		h.ServeHTTP(w, r)
		if w.Code != want {
			t.Fatalf("%s %s: %d, want %d: %s", method, path, w.Code, want, w.Body)
		}
		return w.Body.String()
	}

	c, err := s.Lib.CreateCanvas(t.Context(), "Fixture", nil, "")
	if err != nil {
		t.Fatal(err)
	}
	base := "/api/canvases/" + c.ID
	doc := request(s.ScheduledToken, "GET", base+"/document", "", 200)
	var original library.StudyDocument
	if err := json.Unmarshal([]byte(doc), &original); err != nil {
		t.Fatal(err)
	}
	body := fmt.Sprintf(`{"title":"Review","base_revision":%d,"author":{"kind":"builtin","id":"fixture","label":"Task"},"operations":[{"op_id":"first","op":"add","card":{"id":"review","type":"markdown","layer":%q,"title":"Review","text":"Fixture","w":320,"h":200}}]}`, original.Revision, original.Layers[0].ID)
	var d library.CanvasDraft
	staged := request(s.ScheduledToken, "POST", base+"/drafts", body, 200)
	if err := json.Unmarshal([]byte(staged), &d); err != nil || d.Status != "pending" || d.Author.Kind != "scheduled" {
		t.Fatalf("draft = %s", staged)
	}
	for _, target := range []struct{ method, path string }{
		{"PUT", base + "/document"}, {"POST", base + "/drafts/" + d.ID + "/apply"}, {"POST", base + "/drafts/" + d.ID + "/reject"},
		{"POST", base + "/commits/old/revert"}, {"PATCH", base + "/memory/cards/old"}, {"PUT", "/api/lectures/old/study-canvas"},
		{"PUT", "/api/notebooks/old/canvas"}, {"PUT", "/api/notes"}, {"POST", "/api/schedule"}, {"POST", "/api/quizzes"},
		{"GET", "/api/lectures/old/media"}, {"POST", "/agent/tasks"}, {"GET", "/api/data/export"},
	} {
		request(s.ScheduledToken, target.method, target.path, "{}", 403)
	}
	request("unknown-fixture", "GET", base+"/document", "", 401)
	if got := request(s.Token, "GET", base+"/document", "", 200); got != doc {
		t.Fatal("staging changed the accepted document")
	}
	request(s.Token, "POST", base+"/drafts/"+d.ID+"/apply", "{}", 200)
	var accepted library.StudyDocument
	got := request(s.ScheduledToken, "GET", base+"/document", "", 200)
	if err := json.Unmarshal([]byte(got), &accepted); err != nil || len(accepted.Objects) != 1 || accepted.Objects[0].ID != "review" || accepted.Revision <= original.Revision {
		t.Fatalf("accepted document = %s", got)
	}
}

func TestScheduledImageAccess(t *testing.T) {
	s := folderIntegratedServer(t, t.TempDir())
	s.ScheduledToken = "scheduled-fixture"
	h := s.Handler()
	get := func(path string, want int) string {
		t.Helper()
		r := httptest.NewRequest("GET", "/files/"+path, nil)
		r.Header.Set("Authorization", "Bearer "+s.ScheduledToken)
		w := httptest.NewRecorder()
		h.ServeHTTP(w, r)
		if w.Code != want {
			t.Fatalf("%s: %d, want %d", path, w.Code, want)
		}
		return w.Body.String()
	}
	putFolderIntegration(t, s.Lib.Root, "courses/c/courseware/diagram.png", "figure")
	if get("courses/c/courseware/diagram.png", 200) != "figure" {
		t.Fatal("image body")
	}
	get("courses/c/courseware/", 404)
	get("library.db", 404)
	putFolderIntegration(t, s.Lib.Root, "private/internal.png", "private")
	get("private/internal.png", 404)
	if err := os.Symlink(filepath.Join(s.Lib.Root, "private"), filepath.Join(s.Lib.Root, "courses", "alias")); err != nil {
		if os.IsPermission(err) {
			t.Skip("symlink privilege unavailable")
		}
		t.Fatal(err)
	}
	get("courses/alias/internal.png", 404)
}
