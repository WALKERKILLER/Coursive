package server

import (
	"context"
	"encoding/json"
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
