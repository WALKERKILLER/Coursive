package library

import (
	"context"
	"database/sql"
	"os"
	"slices"
	"strings"

	"github.com/walkerkiller/coursive/daemon/internal/store"
)

func (o StudyObject) externalNote() bool {
	return o.Type == "markdown" && o.NoteID != ""
}

// A note reference grants access only inside its owning lecture or a notebook's
// attached pack. An explicitly referenced library-wide note has no course owner.
func (l *Library) cardNote(ctx context.Context, h CanvasHandle, o StudyObject) (store.Note, error) {
	if !o.externalNote() {
		return store.Note{}, sql.ErrNoRows
	}
	lesson, isLesson := strings.CutPrefix(o.NoteID, "lesson-")
	if isLesson && !notebookID.MatchString(lesson) {
		return store.Note{}, sql.ErrNoRows
	}
	n, err := l.Store.Note(ctx, o.NoteID)
	if err != nil {
		return store.Note{}, err
	}
	if n.LectureID != "" && (h.Kind == "lecture" && n.LectureID != h.LectureID || h.Kind == "notebook" && n.CourseID == "") {
		return store.Note{}, sql.ErrNoRows
	}
	if isLesson && n.LectureID == "" {
		return store.Note{}, sql.ErrNoRows
	}
	if n.CourseID != "" && n.CourseID != h.meta.CourseID && !slices.Contains(h.meta.PackIDs, n.CourseID) {
		return store.Note{}, sql.ErrNoRows
	}
	return n, nil
}

type CanvasNoteEdit struct {
	NoteID   string  `json:"note_id"`
	BaseBody *string `json:"base_body"`
	Body     *string `json:"body"`
}

func (l *Library) CanvasCardNote(ctx context.Context, canvas, card string, edit *CanvasNoteEdit) (store.Note, error) {
	if edit != nil {
		if edit.BaseBody == nil || edit.Body == nil || len(*edit.Body) > 800000 || !validStudyID(edit.NoteID) {
			return store.Note{}, ErrStudyInvalid
		}
		// Reindex acquires mirrorMu before studyMu as well.
		l.mirrorMu.Lock()
		defer l.mirrorMu.Unlock()
	}
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
	h, err := l.openCanvasLocked(ctx, canvas)
	if err != nil {
		return store.Note{}, err
	}
	defer h.Root.Close()
	d, err := h.document()
	if err != nil {
		return store.Note{}, err
	}
	i := cardIndex(d, card)
	if i < 0 {
		return store.Note{}, os.ErrNotExist
	}
	n, err := l.cardNote(ctx, h, d.Objects[i])
	if err != nil || edit == nil {
		return n, err
	}
	if n.ID != edit.NoteID || n.Body != *edit.BaseBody {
		return store.Note{}, ErrStudyConflict
	}
	n.BaseBody = edit.BaseBody
	n.Body = *edit.Body
	n, err = l.saveNoteLocked(ctx, n)
	if err == nil {
		l.canvasIndexDirty = true
	}
	return n, err
}

// A fork or an offline bundle owns its Markdown independently of the source note.
func (l *Library) snapshotCardNote(ctx context.Context, h CanvasHandle, c *StudyObject) error {
	if !c.externalNote() {
		return nil
	}
	n, err := l.cardNote(ctx, h, *c)
	if err != nil {
		return err
	}
	c.Text = n.Body
	c.NoteID = ""
	c.DocumentID = ""
	c.Source = ""
	c.Path = ""
	return nil
}
