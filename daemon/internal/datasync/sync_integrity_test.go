package datasync

import (
	"errors"
	"os"
	"path/filepath"
	"testing"
)

// A remote record manifest may precede its object. Check the old working copy
// and retry after restoring the verified bytes.
func TestIncompleteConcurrentLogRetainsLocalUntilRetry(t *testing.T) {
	remote := t.TempDir()
	a, _ := folderFixture(t)
	b, _ := folderFixture(t)
	configureTest(t, a, remote)
	configureTest(t, b, remote)
	const rel = "agent/usage.jsonl"
	writeFolderTest(t, a.Roots.Data, rel, "{\"id\":\"base\"}\n")
	runFolderTest(t, a)
	runFolderTest(t, b)
	const local = "{\"id\":\"base\"}\n{\"id\":\"local\"}\n"
	const peer = "{\"id\":\"base\"}\n{\"id\":\"peer\"}\n"
	writeFolderTest(t, b.Roots.Data, rel, local)
	writeFolderTest(t, a.Roots.Data, rel, peer)
	runFolderTest(t, a)
	hash, err := hashFile(filepath.Join(a.Roots.Data, rel))
	if err != nil {
		t.Fatal(err)
	}
	obj := filepath.Join(remote, "objects", hash)
	if err = os.WriteFile(obj, []byte("broken"), 0600); err != nil {
		t.Fatal(err)
	}
	if _, err = b.Sync(t.Context()); err == nil {
		t.Fatal("accepted damaged object")
	}
	assertFolderBytes(t, b.Roots.Data, rel, local)
	if err = os.WriteFile(obj, []byte(peer), 0600); err != nil {
		t.Fatal(err)
	}
	runFolderTest(t, b)
	runFolderTest(t, a)
	out, err := os.ReadFile(filepath.Join(a.Roots.Data, rel))
	if err != nil {
		t.Fatal(err)
	}
	assertFolderBytes(t, b.Roots.Data, rel, string(out))
	if _, err = os.Stat(filepath.Join(b.Roots.Library, ConflictDir)); !errors.Is(err, os.ErrNotExist) {
		t.Fatal(err)
	}
}
