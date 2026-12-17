package library

import (
	"database/sql"
	"errors"
	"os"
	"strings"
	"testing"

	"github.com/walkerkiller/coursive/daemon/internal/store"
)

func TestNoteOperationRollsBackAndKeepsLaterUserEdits(t *testing.T) {
	l, st := openLib(t)
	ctx := t.Context()
	const key = "notecard123"
	in := store.Note{Title: "课后笔记", Body: "原文", Source: "agent"}
	manual, err := l.SaveNote(ctx, store.Note{Title: in.Title, Body: "其他笔记"})
	if err != nil {
		t.Fatal(err)
	}
	op, err := newCreationOperation("note", key)
	if err != nil {
		t.Fatal(err)
	}
	allowCommit := rejectMirrorCommit(t, st.DB, "INSERT ON notes")
	_, _, err = l.SaveNoteOperation(ctx, key, in)
	requireMirrorCommitFailure(t, err)
	if _, err := os.Stat(l.Abs(op.path())); !os.IsNotExist(err) {
		t.Fatalf("rejected commit left a creation receipt: %v", err)
	}
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		t.Fatal(err)
	}
	defer root.Close()
	if err := checkUnindexedNoteCreation(root, l.Native.Snapshot().Personal().Dir()+"/materials/notes", op.id); err != nil {
		t.Fatalf("rejected commit left a Markdown file: %v", err)
	}
	allowCommit()
	note, created, err := l.SaveNoteOperation(ctx, key, in)
	if err != nil || !created || note.ID != op.id || note.Path == manual.Path || !strings.Contains(note.Path, in.Title) {
		t.Fatalf("note creation: %+v %t %v", note, created, err)
	}
	note.Title, note.Body = "我的标题", "我的修改"
	note, err = l.SaveNote(ctx, note)
	if err != nil {
		t.Fatal(err)
	}
	recovered, created, err := l.SaveNoteOperation(ctx, key, in)
	if err != nil || created || recovered.ID != note.ID || recovered.Path != note.Path || recovered.Body != note.Body {
		t.Fatalf("did not preserve later editing: %+v %t %v", recovered, created, err)
	}
	in.Title = "另一份笔记"
	if _, _, err = l.SaveNoteOperation(ctx, key, in); !errors.Is(err, ErrStudyConflict) {
		t.Fatalf("changed payload reused identity: %v", err)
	}
	in.Title = "课后笔记"
	if err := l.DeleteNote(ctx, note.ID); err != nil {
		t.Fatal(err)
	}
	if _, _, err = l.SaveNoteOperation(ctx, key, in); !errors.Is(err, ErrCreationUnavailable) {
		t.Fatalf("replayed a deleted note: %v", err)
	}
	if _, err = st.Note(ctx, note.ID); !errors.Is(err, sql.ErrNoRows) {
		t.Fatalf("deleted note returned: %v", err)
	}
}

func TestNoteOperationDoesNotDuplicateRenamedFileBeforeIndex(t *testing.T) {
	l, _ := openLib(t)
	ctx := t.Context()
	const key = "partial123"
	in := store.Note{Title: "同一批笔记", Source: "agent", Body: "这句话只存一份"}
	op, err := newCreationOperation("note", key)
	if err != nil {
		t.Fatal(err)
	}
	source, err := l.SaveNote(ctx, store.Note{ID: op.id, Title: "同步过来的改名", Source: in.Source, Body: in.Body})
	if err != nil {
		t.Fatal(err)
	}
	if err = l.Store.DeleteNote(ctx, op.id); err != nil {
		t.Fatal(err)
	}
	if _, _, err = l.SaveNoteOperation(ctx, key, in); !errors.Is(err, ErrCreationIncomplete) {
		t.Fatalf("partially transferred note was recreated: %v", err)
	}
	if _, err = os.Stat(l.Abs(source.Path)); err != nil {
		t.Fatal(err)
	}
}
