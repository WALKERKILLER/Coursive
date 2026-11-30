package library

import (
	"context"
	"database/sql"
	"errors"
	"io/fs"
	"os"
	"strings"

	"github.com/walkerkiller/coursive/daemon/internal/store"
)

func (l *Library) NoteOperationCreated(ctx context.Context, key string) (bool, error) {
	op, err := newCreationOperation("note", key)
	if err != nil {
		return false, err
	}
	return l.creationStatus(ctx, op, func(ctx context.Context, _ *os.Root, id string) error {
		return l.checkVacantNoteOperation(ctx, id)
	})
}

// SaveNoteOperation replays a new assistant note by its confirmation card.
// Edits to existing notes continue to use their own expected body and title.
func (l *Library) SaveNoteOperation(ctx context.Context, key string, n store.Note) (store.Note, bool, error) {
	op, err := newCreationOperation("note", key)
	if err != nil || n.Source != "agent" || n.ID != "" || n.BaseBody != nil || n.BaseTitle != nil {
		return store.Note{}, false, ErrStudyInvalid
	}
	n.Title, n.Body = noteTitle(n.Title), noteBody(n.Body)
	receipt, err := op.receipt(store.Note{
		Title: n.Title, Body: n.Body, Source: n.Source, CourseID: n.CourseID, LectureID: n.LectureID, Pinned: n.Pinned,
	})
	if err != nil {
		return store.Note{}, false, err
	}
	l.mirrorMu.Lock()
	defer l.mirrorMu.Unlock()
	if err := l.recoverMirrors(ctx); err != nil {
		return store.Note{}, false, err
	}
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return store.Note{}, false, err
	}
	defer root.Close()
	matched, err := op.match(ctx, root, receipt)
	if err != nil {
		return store.Note{}, false, err
	}
	if matched {
		saved, err := l.Store.Note(ctx, op.id)
		if errors.Is(err, sql.ErrNoRows) {
			err = ErrCreationUnavailable
		}
		return saved, false, err
	}
	n.ID, n.CreateOnly = op.id, true
	saved, err := l.saveNoteLocked(ctx, root, n, &receipt)
	return saved, err == nil, err
}

func (l *Library) checkVacantNoteOperation(ctx context.Context, id string) error {
	if _, err := l.Store.Note(ctx, id); err == nil {
		return ErrCreationIncomplete
	} else if !errors.Is(err, sql.ErrNoRows) {
		return err
	}
	return nil
}

func checkUnindexedNoteCreation(root *os.Root, dir, id string) error {
	files, err := fs.ReadDir(root.FS(), dir)
	if err != nil {
		return err
	}
	for _, file := range files {
		if strings.HasSuffix(file.Name(), "-"+id+".md") {
			return ErrCreationIncomplete
		}
	}
	return nil
}
