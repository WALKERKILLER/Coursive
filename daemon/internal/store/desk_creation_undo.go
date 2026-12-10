package store

import (
	"context"
	"database/sql"
	"errors"
)

var ErrDeskCreationInUse = errors.New("资料已修改或仍在使用")

// The index check and archival move share a mirror transaction. In particular,
// the foreign-key cascade from courses must never remove another lesson.
func (s *Store) ArchiveDeskCreation(ctx context.Context, token, kind, id string, check func(any) error, move func() error) error {
	return s.mirrorFiles(ctx, token, func(tx *sql.Tx) error {
		var row any
		var e error
		switch kind {
		case "course":
			row, e = scanCourse(tx.QueryRowContext(ctx, `SELECT `+courseCols+` FROM courses c WHERE c.id=?`, id))
		case "lecture":
			row, e = scanLecture(tx.QueryRowContext(ctx, `SELECT `+lectureCols+` FROM lectures l WHERE l.id=?`, id))
		case "canvas":
		default:
			return ErrDeskCreationInUse
		}
		if e != nil {
			return e
		}
		if e := check(row); e != nil {
			return e
		}
		if kind == "canvas" {
			return nil
		}
		col := "course_id"
		table := "courses"
		related := []string{"lectures", "notes", "jobs", "schedule", "activity", "quizzes"}
		if kind == "lecture" {
			col = "lecture_id"
			table = "lectures"
			related = []string{"assets", "slides", "segments", "notes", "jobs", "playback", "bookmarks", "schedule", "timeline", "activity", "quizzes"}
		}
		for _, t := range related {
			var present bool
			if e := tx.QueryRowContext(ctx, "SELECT EXISTS(SELECT 1 FROM "+t+" WHERE "+col+"=?)", id).Scan(&present); e != nil {
				return e
			}
			if present {
				return ErrDeskCreationInUse
			}
		}
		res, e := tx.ExecContext(ctx, "DELETE FROM "+table+" WHERE id=?", id)
		if e != nil {
			return e
		}
		n, e := res.RowsAffected()
		if n != 1 && e == nil {
			return ErrDeskCreationInUse
		}
		return e
	}, move)
}
