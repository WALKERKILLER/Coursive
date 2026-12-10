package datasync

import "testing"

func TestScopedFolderRetainsAccessForTransfer(t *testing.T) {
	svc, library := folderFixture(t)
	target := t.TempDir()
	releases := 0
	svc.AcquireFolder = func(handle string) (string, func(), error) {
		if handle != "bookmark:fixture" {
			t.Fatalf("unexpected handle %q", handle)
		}
		return target, func() { releases++ }, nil
	}
	settings := config{LocalFolder: "bookmark:fixture"}
	storage, err := svc.folderStorage(settings)
	if err != nil {
		t.Fatal(err)
	}
	if releases != 0 {
		t.Fatal("access released before transfer")
	}
	storage.close()
	if releases != 1 {
		t.Fatal("access retained after close")
	}
	target = library
	if _, err := svc.folderStorage(settings); err == nil || releases != 2 {
		t.Fatalf("rejected directory must release its lease: %v, releases=%d", err, releases)
	}
}
