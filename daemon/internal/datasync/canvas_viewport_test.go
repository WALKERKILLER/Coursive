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

func TestEmptyMaterialFoldersTravelAndRenameWithinSelectedCourse(t *testing.T) {
	a, ar := folderFixture(t)
	b, br := folderFixture(t)
	exchange := t.TempDir()
	writeFolderTest(t, ar, "courses/C/course.json", `{"id":"local-pilot","title":"C"}`)
	base := "courses/C/materials/"
	marker := ".coursive-directory"
	writeFolderTest(t, ar, base+"week/"+marker, "")
	writeFolderTest(t, ar, base+"week/notes/"+marker, "")
	writeFolderTest(t, ar, base+"week/.coursive/private", "local")
	writeFolderTest(t, ar, "courses/C/.coursive/mineru/hash/full.md", "derived")
	for _, bad := range []string{"library/courses/C/.coursive/" + marker, "library/courses/C/materials/.secret/" + marker, "library/notes/a/" + marker} {
		if _, ok := a.Roots.Abs(bad); ok {
			t.Fatalf("accepted %s", bad)
		}
	}
	configureTest(t, a, exchange)
	configureTest(t, b, exchange)
	runFolderTest(t, a)
	runFolderTest(t, b)
	if _, err := os.Stat(filepath.Join(br, base, "week/notes")); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(filepath.Join(br, base, "week/.coursive")); !os.IsNotExist(err) {
		t.Fatal("sent private files")
	}
	if err := os.Rename(filepath.Join(ar, base, "week"), filepath.Join(ar, base, "term")); err != nil {
		t.Fatal(err)
	}
	runFolderTest(t, a)
	runFolderTest(t, b)
	if _, err := os.Stat(filepath.Join(br, base, "week")); !os.IsNotExist(err) {
		t.Fatal("stale folder", err)
	}
	if _, err := os.Stat(filepath.Join(br, base, "term/notes")); err != nil {
		t.Fatal(err)
	}
}

func TestMaterialFolderPruningPreservesReplacementFile(t *testing.T) {
	roots := Roots{Library: t.TempDir()}
	dir := filepath.Join(roots.Library, "courses", "c", "materials")
	if err := os.MkdirAll(dir, 0700); err != nil {
		t.Fatal(err)
	}
	target := filepath.Join(dir, "notes")
	if err := os.WriteFile(target, []byte("local replacement"), 0600); err != nil {
		t.Fatal(err)
	}
	roots.pruneMaterialFolders([]string{"library/courses/c/materials/notes/.coursive-directory"})
	if got, err := os.ReadFile(target); err != nil || string(got) != "local replacement" {
		t.Fatalf("lost local replacement: %q %v", got, err)
	}
}
