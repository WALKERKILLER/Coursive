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

const orphanMirrorCommitRetention = 7 * 24 * time.Hour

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

// ForgetMirrorCommit drops a token whose journal has been removed.
func (s *Store) ForgetMirrorCommit(ctx context.Context, token string) error {
	_, err := s.DB.ExecContext(ctx, `DELETE FROM mirror_commits WHERE token = ?`, token)
	return err
}

// PruneOrphanMirrorCommits is safe after the library confirms its journal
// directory is empty.
func (s *Store) PruneOrphanMirrorCommits(ctx context.Context) error {
	_, err := s.DB.ExecContext(ctx, `DELETE FROM mirror_commits WHERE at < ?`, time.Now().Add(-orphanMirrorCommitRetention).Unix())
	return err
}

// mirrored commits the index together with the token after publish succeeds.
// The library owns recovery of published files when the transaction fails.
func (s *Store) mirrored(ctx context.Context, token string, change, publish func(*sql.Tx) error) error {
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
	if publish != nil {
		if err := publish(tx); err != nil {
			return err
		}
	}
	return tx.Commit()
}

// mirrorFiles is used when the library journal settles files after the
// transaction outcome is known, including an ambiguous commit error.
func (s *Store) mirrorFiles(ctx context.Context, token string, change func(*sql.Tx) error, write func() error) error {
	if write == nil {
		return s.mirrored(ctx, token, change, nil)
	}
	return s.mirrored(ctx, token, change, func(*sql.Tx) error { return write() })
}
