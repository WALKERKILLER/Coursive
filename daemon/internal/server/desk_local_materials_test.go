package server

import (
	"bytes"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/walkerkiller/coursive/daemon/internal/pdftest"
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

func TestDeskNamesAReaderForAParsedPDF(t *testing.T) {
	pdftest.RequirePagedRenderer(t)
	f := newAppFixture(t)
	parser := new(recordingCloud)
	parser.mode.Store("flash")
	f.server.bridge.parser = parser
	key := f.grant()["key"].(string)
	canvas, scope := f.createBound(key)
	file := filepath.Join(t.TempDir(), "slides.pdf")
	pdftest.WriteTwoPagePDF(t, file)
	pdf, err := os.ReadFile(file)
	if err != nil {
		t.Fatal(err)
	}
	a, err := f.server.Lib.ImportCourseware(t.Context(), "math-1", "slides.pdf", bytes.NewReader(pdf), 1<<20)
	if err != nil {
		t.Fatal(err)
	}
	if _, err = f.server.Lib.GenerateCourseware(t.Context(), a, 1<<20, func(_, out string) (int, string, error) {
		return 2, "fixture", errors.Join(os.Mkdir(out, 0o700), os.WriteFile(filepath.Join(out, "full.md"), []byte("Parsed"), 0o600))
	}); err != nil {
		t.Fatal(err)
	}
	list := f.tool(scope, "list_local_materials", map[string]string{"lecture_id": "math-1"}, 200).(map[string]any)
	item := list["items"].([]any)[0].(map[string]any)
	how, _ := list["how"].(map[string]any)["read_parsed_text"].(string)
	if item["parse"] != "done" || !strings.Contains(how, "read_material_page(") {
		t.Fatalf("listing = %+v", list)
	}
	args := map[string]any{"canvas_id": canvas, "path": item["folder_path"], "page": 1}
	f.tool(scope, "read_material_page", args, 200)
	// The app's parse is not what read_material_passage opens.
	f.tool(scope, "read_material_passage", map[string]any{"canvas_id": canvas, "path": item["folder_path"], "limit": 100}, 409)
}
