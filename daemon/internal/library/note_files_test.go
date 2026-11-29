package library

import (
	"bytes"
	"context"
	"database/sql"
	"errors"
	"os"
	"path/filepath"
	"testing"

	"github.com/walkerkiller/coursive/daemon/internal/store"
)

func TestNoteCommitFailureKeepsDiskAndIndex(t *testing.T) {
	for _, operation := range []string{"create", "edit", "rename", "delete"} {
		t.Run(operation, func(t *testing.T) {
			l, st := openLib(t)
			ctx := context.Background()
			n := store.Note{ID: "n1", Title: "old", Body: "before"}
			var before []byte
			if operation != "create" {
				var err error
				n, err = l.SaveNote(ctx, n)
				if err != nil {
					t.Fatal(err)
				}
				before, err = os.ReadFile(l.Abs(n.Path))
				if err != nil {
					t.Fatal(err)
				}
			}
			event := map[string]string{"create": "INSERT", "edit": "UPDATE", "rename": "UPDATE", "delete": "DELETE"}[operation]
			allowCommit := rejectMirrorCommit(t, st.DB, event+" ON notes")
			var err error
			n.Body = "after"
			if operation == "rename" {
				n.Title = "new"
			}
			if operation == "delete" {
				err = l.DeleteNote(ctx, n.ID)
			} else {
				_, err = l.SaveNote(ctx, n)
			}
			requireMirrorCommitFailure(t, err)
			got, err := st.Note(ctx, n.ID)
			files, globErr := filepath.Glob(l.Abs("notes/*.md"))
			if globErr != nil {
				t.Fatal(globErr)
			}
			if operation == "create" {
				if !errors.Is(err, sql.ErrNoRows) || len(files) != 0 {
					t.Fatalf("orphan note after failed create: %v %v", files, err)
				}
			} else {
				if err != nil || got.Title != "old" || got.Body != "before" || len(files) != 1 || files[0] != l.Abs(n.Path) {
					t.Fatalf("after failed %s: %+v, %v, files %v", operation, got, err, files)
				}
				raw, err := os.ReadFile(files[0])
				if err != nil || !bytes.Equal(before, raw) {
					t.Fatalf("original Markdown changed: %q, %v", raw, err)
				}
			}
			allowCommit()
			if operation == "delete" {
				err = l.DeleteNote(ctx, n.ID)
			} else {
				_, err = l.SaveNote(ctx, n)
			}
			if err != nil || journals(t, l) != 0 {
				t.Fatalf("retry failed: %v", err)
			}
			if _, err := l.Reindex(ctx); err != nil {
				t.Fatal(err)
			}
			got, err = st.Note(ctx, n.ID)
			if operation == "delete" {
				if !errors.Is(err, sql.ErrNoRows) {
					t.Fatalf("deleted note returned after reindex: %+v, %v", got, err)
				}
			} else if err != nil || got.Title != n.Title || got.Body != n.Body {
				t.Fatalf("saved note changed during reindex: %+v, %v", got, err)
			}
		})
	}
}

func TestDeleteNoteKeepsIndexWhenPathIsADirectory(t *testing.T) {
	l, st := openLib(t)
	ctx := context.Background()
	n, err := l.SaveNote(ctx, store.Note{Title: "draft", Body: "user text"})
	if err != nil {
		t.Fatal(err)
	}
	if err = os.Remove(l.Abs(n.Path)); err != nil {
		t.Fatal(err)
	}
	if err = os.Mkdir(l.Abs(n.Path), 0700); err != nil {
		t.Fatal(err)
	}
	if err = l.DeleteNote(ctx, n.ID); err == nil {
		t.Fatal("removed a directory in place of a note")
	}
	if _, err = st.Note(ctx, n.ID); err != nil {
		t.Fatal(err)
	}
}

func TestReindexedNestedNoteCanBeMovedAndDeleted(t *testing.T) {
	l, st := openLib(t)
	ctx := context.Background()
	n, err := l.SaveNote(ctx, store.Note{Title: "old", Body: "before"})
	if err != nil {
		t.Fatal(err)
	}
	const nested = "notes/user-folder/old.md"
	if err := os.MkdirAll(filepath.Dir(l.Abs(nested)), 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.Rename(l.Abs(n.Path), l.Abs(nested)); err != nil {
		t.Fatal(err)
	}
	if _, err := l.Reindex(ctx); err != nil {
		t.Fatal(err)
	}
	indexed, err := st.Note(ctx, n.ID)
	if err != nil || indexed.Path != nested {
		t.Fatalf("reindex read %+v, %v", indexed, err)
	}
	n.BaseBody, n.Body, n.Title = &indexed.Body, "after", "new"
	renamed, err := l.SaveNote(ctx, n)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(l.Abs(nested)); !os.IsNotExist(err) {
		t.Fatalf("the old file survived: %v", err)
	}
	if err := l.DeleteNote(ctx, renamed.ID); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(l.Abs(renamed.Path)); !os.IsNotExist(err) {
		t.Fatalf("the renamed file survived delete: %v", err)
	}
}
