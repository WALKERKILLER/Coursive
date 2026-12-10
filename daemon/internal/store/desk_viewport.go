package store

import (
	"context"
	"database/sql"
	"errors"
)

// DeskViewport uses world coordinates supplied by the local canvas window.
type DeskViewport [4]float64

func (s *Store) SaveDeskViewport(ctx context.Context, canvas string, v DeskViewport) error {
	_, err := s.DB.ExecContext(ctx, `INSERT INTO desk_viewports(canvas_id,x,y,width,height) VALUES(?,?,?,?,?)
		ON CONFLICT(canvas_id) DO UPDATE SET x=excluded.x,y=excluded.y,width=excluded.width,height=excluded.height
		WHERE (x,y,width,height) != (excluded.x,excluded.y,excluded.width,excluded.height)`,
		canvas, v[0], v[1], v[2], v[3])
	return err
}

func (s *Store) DeskViewport(ctx context.Context, canvas string) (DeskViewport, bool, error) {
	var v DeskViewport
	err := s.DB.QueryRowContext(ctx, `SELECT x,y,width,height FROM desk_viewports WHERE canvas_id=?`, canvas).Scan(&v[0], &v[1], &v[2], &v[3])
	if errors.Is(err, sql.ErrNoRows) {
		return v, false, nil
	}
	return v, err == nil, err
}
