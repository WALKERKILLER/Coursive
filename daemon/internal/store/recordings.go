package store

import (
	"context"
	"database/sql"
	"encoding/json"
)

// Recording is a lecture video kept outside the library on this device.
type Recording struct {
	LectureID string
	Path      string // absolute
	Size      int64  // 0 while its download is unfinished
	Modified  int64  // Unix seconds
	Meta      json.RawMessage
}

func (s *Store) Recording(ctx context.Context, lectureID string) (Recording, error) {
	r := Recording{LectureID: lectureID}
	var meta string
	err := s.DB.QueryRowContext(ctx, `SELECT path,size,modified,meta_json FROM device.recordings WHERE lecture_id=?`, lectureID).
		Scan(&r.Path, &r.Size, &r.Modified, &meta)
	r.Meta = json.RawMessage(meta)
	return r, err
}

// RecordingPathTaken reports whether another lecture owns the path.
func (s *Store) RecordingPathTaken(ctx context.Context, lectureID, path string) (bool, error) {
	var taken bool
	err := s.DB.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM device.recordings WHERE path=? AND lecture_id<>?)`, path, lectureID).Scan(&taken)
	return taken, err
}

// ReserveRecording gives a download its path before any bytes arrive.
func (s *Store) ReserveRecording(ctx context.Context, lectureID, path string) error {
	_, err := s.DB.ExecContext(ctx, `INSERT INTO device.recordings(lecture_id,path) VALUES(?,?)
 ON CONFLICT(lecture_id) DO UPDATE SET path=excluded.path,size=0,modified=0,meta_json='{}'`, lectureID, path)
	return err
}

func (s *Store) FinishRecording(ctx context.Context, r Recording, durationS int64, thumb string) error {
	return s.updateDetails(ctx, func(tx *sql.Tx) error {
		if err := setLectureMedia(ctx, tx, r.LectureID, durationS, thumb); err != nil {
			return err
		}
		res, err := tx.ExecContext(ctx, `UPDATE device.recordings SET size=?,modified=?,meta_json=? WHERE lecture_id=? AND path=?`,
			r.Size, r.Modified, string(r.Meta), r.LectureID, r.Path)
		if err != nil {
			return err
		}
		if n, err := res.RowsAffected(); err != nil || n != 1 {
			return sql.ErrNoRows
		}
		return nil
	})
}

func (s *Store) ForgetRecording(ctx context.Context, lectureID string) error {
	_, err := s.DB.ExecContext(ctx, `DELETE FROM device.recordings WHERE lecture_id=?`, lectureID)
	return err
}

func (s *Store) RecordingTotals(ctx context.Context) (count, bytes int64, err error) {
	err = s.DB.QueryRowContext(ctx, `SELECT COUNT(*),COALESCE(SUM(size),0) FROM device.recordings WHERE size>0`).Scan(&count, &bytes)
	return count, bytes, err
}
