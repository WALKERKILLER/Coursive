package library

import (
	"context"
	"path/filepath"
	"testing"

	"github.com/walkerkiller/coursive/daemon/internal/store"
)

func newTestLibrary(t *testing.T) (*Library, context.Context) {
	t.Helper()
	ctx := context.Background()
	root := t.TempDir()
	st, err := store.Open(filepath.Join(root, "library.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { st.Close() })
	lib, err := Open(root, st)
	if err != nil {
		t.Fatal(err)
	}
	return lib, ctx
}
