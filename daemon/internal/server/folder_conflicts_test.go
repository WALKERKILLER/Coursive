package server

import (
	"context"
	"crypto/sha256"
	"encoding/json"
	"fmt"
	"github.com/walkerkiller/coursive/daemon/internal/datasync"
	"github.com/walkerkiller/coursive/daemon/internal/events"
	"github.com/walkerkiller/coursive/daemon/internal/library"
	"github.com/walkerkiller/coursive/daemon/internal/store"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestFolderConflictCanBeReadAndAcknowledgedWithoutDeletingCopy(t *testing.T) {
	root := t.TempDir()
	data := t.TempDir()
	st, e := store.Open(filepath.Join(root, "library.db"))
	if e != nil {
		t.Fatal(e)
	}
	defer st.Close()
	lib, e := library.Open(root, st)
	if e != nil {
		t.Fatal(e)
	}
	s := &Server{St: st, Lib: lib, Data: &datasync.Service{Roots: datasync.Roots{Library: root, Data: data}}, Bus: events.New(), Ctx: context.Background()}
	p := filepath.Join(root, datasync.ConflictDir, "folder-test", "library", "courses", "速成", "note.md")
	os.MkdirAll(filepath.Dir(p), 0700)
	os.WriteFile(p, []byte("kept draft"), 0600)
	rows, e := s.folderConflicts(nil, httptest.NewRequest("GET", "/", nil))
	if e != nil {
		t.Fatal(e)
	}
	list := rows.([]map[string]any)
	if len(list) != 1 {
		t.Fatal(list)
	}
	id := list[0]["id"].(string)
	req := httptest.NewRequest("GET", "/", nil)
	req.SetPathValue("conflict", id)
	v, e := s.folderConflict(nil, req)
	if e != nil {
		t.Fatal(e)
	}
	if v.(map[string]any)["body"] != "kept draft" {
		t.Fatal(v)
	}
	body, _ := json.Marshal(map[string]string{"action": "keep", "expected_hash": ""})
	req = httptest.NewRequest("POST", "/", strings.NewReader(string(body)))
	req.SetPathValue("conflict", id)
	if _, e = s.folderConflict(nil, req); e != nil {
		t.Fatal(e)
	}
	rows, e = s.folderConflicts(nil, req)
	if e != nil || len(rows.([]map[string]any)) != 0 {
		t.Fatal(rows, e)
	}
	if _, e = os.Stat(p); e != nil {
		t.Fatal("acknowledgement deleted recovery copy")
	}
}

func TestCanvasReplacementRecoveryDoesNotRequireConflictChoice(t *testing.T) {
	ctx := context.Background()
	root := t.TempDir()
	st, err := store.Open(filepath.Join(root, "library.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	st.UpsertCourse(ctx, store.Course{ID: "c", Title: "速成"})
	st.UpsertLectures(ctx, []store.Lecture{{ID: "l", CourseID: "c", Title: "第一课"}})
	lib, err := library.Open(root, st)
	if err != nil {
		t.Fatal(err)
	}
	if _, err = lib.CanvasDocument(ctx, "lec:l", nil); err != nil {
		t.Fatal(err)
	}
	s := &Server{Token: "fixture", St: st, Lib: lib, Bus: events.New(), Ctx: ctx}
	const body = `{"revision":4, "strokes":[{"id":"ink","anchor":"rotated","points":[[20.25,17.5,0.17],[32,19,0.83]]}]}`
	handler := s.Handler()
	save := func(id, payload string, want int) {
		t.Helper()
		r := httptest.NewRequest("POST", "/api/canvases/"+id+"/recovery-copy", strings.NewReader(payload))
		r.Header.Set("Authorization", "Bearer fixture")
		w := httptest.NewRecorder()
		handler.ServeHTTP(w, r)
		if w.Code != want {
			t.Fatalf("recovery %s: got %d, want %d: %s", id, w.Code, want, w.Body)
		}
	}
	book, err := lib.CreateCanvas(ctx, "Desk", nil, "")
	if err != nil {
		t.Fatal(err)
	}
	lec, err := st.Lecture(ctx, "l")
	if err != nil {
		t.Fatal(err)
	}
	save("lec:missing", body, 404)
	save("lec:l", "{", 400)
	copyRoot := filepath.Join(root, datasync.TrashDir, fmt.Sprintf("canvas-draft-%x", sha256.Sum256([]byte(body))), "library")
	for _, owner := range []struct{ id, dir string }{{"lec:l", lec.Dir}, {book.ID, "notebooks/" + strings.TrimPrefix(book.ID, "nb:")}} {
		before, err := lib.CanvasDocument(ctx, owner.id, nil)
		if err != nil {
			t.Fatal(err)
		}
		save(owner.id, body, 200)
		save(owner.id, body, 200)
		file := filepath.Join(copyRoot, owner.dir, "study-canvas.json")
		if b, err := os.ReadFile(file); err != nil || string(b) != body {
			t.Fatal("recovery copy differs from submitted bytes", err)
		}
		after, err := lib.CanvasDocument(ctx, owner.id, nil)
		if err != nil || before.BaseHash != after.BaseHash || before.Revision != after.Revision {
			t.Fatal("copy changed the live board", err)
		}
		if err := os.WriteFile(file, []byte(strings.Repeat("x", len(body))), 0600); err != nil {
			t.Fatal(err)
		}
		save(owner.id, body, 409)
		if b, err := os.ReadFile(file); err != nil || string(b) != strings.Repeat("x", len(body)) {
			t.Fatal("changed recovery copy was overwritten", err)
		}
	}
	rows, err := s.folderConflicts(nil, nil)
	if err != nil || len(rows.([]map[string]any)) != 0 {
		t.Fatal("recovery incorrectly requires a conflict choice", rows, err)
	}
	if err := os.Rename(filepath.Join(root, datasync.TrashDir), filepath.Join(root, "saved")); err != nil {
		t.Fatal(err)
	}
	outside := t.TempDir()
	if err := os.Symlink(outside, filepath.Join(root, datasync.TrashDir)); err != nil {
		t.Skipf("symlinks unavailable: %v", err)
	}
	save("lec:l", body, 400)
	if entries, err := os.ReadDir(outside); err != nil || len(entries) != 0 {
		t.Fatal("recovery copy followed a symlink", err)
	}
}
