package store

import (
	"context"
	"encoding/json"
	"strings"
)

// RemoteWork is one request between two devices of the same owner, on the
// device that asked (Mine) or on the one that runs it.
type RemoteWork struct {
	Mine               bool
	Device, ID         string
	Capability         string
	Args               string
	State, Reason      string
	Progress           float64
	Created, ExpiresAt int64
}

const remoteWorkColumns = "mine,device_id,id,capability,args,state,reason,progress,created_at,expires_at"

func scanRemoteWork(row interface{ Scan(...any) error }) (w RemoteWork, err error) {
	err = row.Scan(&w.Mine, &w.Device, &w.ID, &w.Capability, &w.Args, &w.State, &w.Reason, &w.Progress, &w.Created, &w.ExpiresAt)
	return w, err
}

// AddRemoteWork stores w. It drops rows created before cutoff, except requests
// of this device that are not finished.
func (s *Store) AddRemoteWork(ctx context.Context, w RemoteWork, finished []string, cutoff int64) error {
	tx, err := s.DB.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()
	states, _ := json.Marshal(finished)
	if _, err = tx.ExecContext(ctx, "DELETE FROM device.remote_work WHERE created_at<? AND (mine=0 OR state IN (SELECT value FROM json_each(?)))", cutoff, string(states)); err != nil {
		return err
	}
	if _, err = tx.ExecContext(ctx, "INSERT INTO device.remote_work("+remoteWorkColumns+") VALUES(?,?,?,?,?,?,?,?,?,?)",
		w.Mine, w.Device, w.ID, w.Capability, w.Args, w.State, w.Reason, w.Progress, w.Created, w.ExpiresAt); err != nil {
		return err
	}
	return tx.Commit()
}

// RemoteWorkByID returns sql.ErrNoRows for a request that is not stored.
func (s *Store) RemoteWorkByID(ctx context.Context, mine bool, device, id string) (RemoteWork, error) {
	return scanRemoteWork(s.DB.QueryRowContext(ctx, "SELECT "+remoteWorkColumns+" FROM device.remote_work WHERE mine=? AND device_id=? AND id=?", mine, device, id))
}

// RemoteWorks lists requests from the oldest. states limits the list.
func (s *Store) RemoteWorks(ctx context.Context, mine bool, states ...string) ([]RemoteWork, error) {
	query, args := "SELECT "+remoteWorkColumns+" FROM device.remote_work WHERE mine=?", []any{mine}
	if len(states) > 0 {
		query += " AND state IN (?" + strings.Repeat(",?", len(states)-1) + ")"
		for _, state := range states {
			args = append(args, state)
		}
	}
	rows, err := s.DB.QueryContext(ctx, query+" ORDER BY created_at, rowid", args...)
	if err != nil {
		return nil, err
	}
	defer func() { _ = rows.Close() }()
	out := []RemoteWork{}
	for rows.Next() {
		w, err := scanRemoteWork(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, w)
	}
	return out, rows.Err()
}

// MoveRemoteWork records a new state if w is still in the state it was read
// in, and reports whether it was.
func (s *Store) MoveRemoteWork(ctx context.Context, w RemoteWork, state, reason string, progress float64) (bool, error) {
	done, err := s.DB.ExecContext(ctx, "UPDATE device.remote_work SET state=?,reason=?,progress=? WHERE mine=? AND device_id=? AND id=? AND state=?",
		state, reason, progress, w.Mine, w.Device, w.ID, w.State)
	if err != nil {
		return false, err
	}
	n, err := done.RowsAffected()
	return n == 1, err
}

// ForgetRemoteWork deletes one of this device's requests, or without an ID
// those in the given states.
func (s *Store) ForgetRemoteWork(ctx context.Context, id string, states []string) error {
	if id != "" {
		_, err := s.DB.ExecContext(ctx, "DELETE FROM device.remote_work WHERE mine=1 AND id=?", id)
		return err
	}
	list, _ := json.Marshal(states)
	_, err := s.DB.ExecContext(ctx, "DELETE FROM device.remote_work WHERE mine=1 AND state IN (SELECT value FROM json_each(?))", string(list))
	return err
}
