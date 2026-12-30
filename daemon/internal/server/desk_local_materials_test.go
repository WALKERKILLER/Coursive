package server

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestDeskLocalMaterialsFollowTrustAndNameReaders(t *testing.T) {
	f := newAppFixture(t)
	_, lec, _, err := f.server.Lib.EnsureLecture(t.Context(), "math-1")
	if err != nil {
		t.Fatal(err)
	}
	dir := filepath.Join(f.server.Lib.Root, filepath.FromSlash(lec.Dir))
	if err := os.MkdirAll(dir, 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "notes.txt"), []byte("Exact source"), 0o600); err != nil {
		t.Fatal(err)
	}
	key := f.grant()["key"].(string)
	f.tool(key, "list_local_materials", map[string]string{"lecture_id": "math-1"}, 403)

	canvas, scope := f.createBound(key)
	f.tool(scope, "list_local_materials", map[string]string{"course_id": "science"}, 403)
	list := f.tool(scope, "list_local_materials", map[string]string{"course_id": "math"}, 200).(map[string]any)
	if list["directory"] != nil {
		t.Error("a scoped client received the library location")
	}
	item := list["items"].([]any)[0].(map[string]any)
	if item["name"] != "notes.txt" || !strings.HasPrefix(list["how"].(map[string]any)["read_text"].(string), "read_material_passage(") {
		t.Fatalf("listing = %+v", list)
	}
	read := f.tool(scope, "read_material_passage", map[string]any{"canvas_id": canvas, "path": item["folder_path"], "limit": 100}, 200).(map[string]any)
	if read["text"] != "Exact source" {
		t.Errorf("folder_path did not open the listed file: %+v", read)
	}

	f.policy("full")
	key = f.grant()["key"].(string)
	list = f.tool(key, "list_local_materials", map[string]string{"course_id": "science"}, 200).(map[string]any)
	if dir, _ := list["directory"].(string); !filepath.IsAbs(dir) {
		t.Errorf("full trust directory = %q", dir)
	}
	f.tool(key, "list_local_materials", map[string]string{}, 400)
}
