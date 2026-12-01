package datasync

import (
	"os"
	"path/filepath"
	"testing"
)

func TestViewportNeverTransfersAlongsideCanvas(t *testing.T) {
	roots := Roots{Library: t.TempDir(), Data: t.TempDir()}
	for _, dir := range []string{"notebooks/test", "courses/course/lesson"} {
		if err := os.MkdirAll(filepath.Join(roots.Library, dir), 0700); err != nil {
			t.Fatal(err)
		}
		for _, name := range []string{"study-canvas.json", "viewport.local.json"} {
			if err := os.WriteFile(filepath.Join(roots.Library, dir, name), []byte("{}"), 0600); err != nil {
				t.Fatal(err)
			}
		}
		if _, allowed := roots.Abs("library/" + dir + "/viewport.local.json"); allowed {
			t.Fatal("incoming viewport accepted")
		}
	}
	files, err := roots.ScanLibrary(true)
	if err != nil {
		t.Fatal(err)
	}
	if len(files) != 2 {
		t.Fatal(files)
	}
	for _, f := range files {
		if filepath.Base(f.Abs) != "study-canvas.json" {
			t.Fatal(f.Path)
		}
	}
}
