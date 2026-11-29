package store

import (
	"context"
	"database/sql"
	"time"
)

// Mirror commits: a library write that changes the index and a JSON file
// together records a token in its transaction, so that recovery after a
// crash can tell whether a journaled file change belongs to committed index
// state (library.recoverMirrors).

// MirrorCommitsKept is how long tokens whose journal was lost are kept.
const MirrorCommitsKept = 7 * 24 * time.Hour

func markMirrorCommit(ctx context.Context, q querier, token string) error {
	if token == "" {
		return nil
	}
	_, err := q.ExecContext(ctx, `INSERT INTO mirror_commits(token, at) VALUES(?, ?)`, token, time.Now().Unix())
	return err
}

// MirrorCommitted reports whether the transaction that recorded token committed.
func (s *Store) MirrorCommitted(ctx context.Context, token string) (bool, error) {
	var n int
	err := s.DB.QueryRowContext(ctx, `SELECT count(*) FROM mirror_commits WHERE token = ?`, token).Scan(&n)
	return n > 0, err
}

// ForgetMirrorCommit drops token, and tokens older than MirrorCommitsKept.
func (s *Store) ForgetMirrorCommit(ctx context.Context, token string) error {
	_, err := s.DB.ExecContext(ctx, `DELETE FROM mirror_commits WHERE token = ? OR at < ?`, token, time.Now().Add(-MirrorCommitsKept).Unix())
	return err
}

// mirrored runs change in a transaction, records token (see
// MirrorCommitted) and then mirror; a mirror failure rolls the change back,
// and a commit failure calls the mirror's undo, so the index and the file
// copy agree whatever fails.
func (s *Store) mirrored(ctx context.Context, token string, change func(tx *sql.Tx) error, mirror func(tx *sql.Tx) (func(), error)) error {
	tx, err := s.DB.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if err := change(tx); err != nil {
		return err
	}
	if err := markMirrorCommit(ctx, tx, token); err != nil {
		return err
	}
	undo, err := mirror(tx)
	if err != nil {
		return err
	}
	if err := commitTx(tx); err != nil {
		undo()
		return err
	}
	return nil
}

// mirrorFiles is used when the library journal settles files after the
// transaction outcome is known, including an ambiguous commit error.
func (s *Store) mirrorFiles(ctx context.Context, token string, change func(*sql.Tx) error, write func() error) error {
	return s.mirrored(ctx, token, change, func(*sql.Tx) (func(), error) {
		return func() {}, write()
	})
}
