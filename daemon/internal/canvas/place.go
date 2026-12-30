package canvas

import (
	"context"
	"errors"
	"os"
	"sync"

	"github.com/walkerkiller/coursive/daemon/internal/canvasfiles"
)

// Another device of the learner compares these to know whether it already has
// the version last seen here. Contract: docs/specs/0060-device-links.md

type lastTips struct {
	mu     sync.Mutex
	canvas string
	tips   canvasfiles.Tips
}

// CanvasTips names the newest changes of a canvas.
func (l *Service) CanvasTips(ctx context.Context, id string) ([]string, error) {
	l.tips.mu.Lock()
	defer l.tips.mu.Unlock()
	if l.tips.canvas != id {
		l.tips.canvas, l.tips.tips = id, canvasfiles.Tips{}
	}
	err := l.withBoard(ctx, id, func(board *os.Root) (err error) {
		l.tips.tips, err = canvasfiles.ReadTips(board, l.tips.tips)
		return err
	})
	return l.tips.tips.IDs, err
}

// CanvasShows reports whether a canvas here includes every named change.
func (l *Service) CanvasShows(ctx context.Context, id string, changes []string) (bool, error) {
	shows := len(changes) == 0
	err := l.withBoard(ctx, id, func(board *os.Root) (err error) {
		shows, err = canvasfiles.Shows(board, changes)
		return err
	})
	return shows, err
}

func (l *Service) withBoard(ctx context.Context, id string, do func(*os.Root) error) error {
	r, err := os.OpenRoot(l.Root)
	if err != nil {
		return err
	}
	defer r.Close()
	defer l.Entities.Acquire(l.boardKey(id))()
	ref, err := l.CanvasRefLocked(ctx, r, id)
	if err != nil {
		return err
	}
	board, err := r.OpenRoot(ref.Dir + "/" + canvasfiles.Directory)
	if errors.Is(err, os.ErrNotExist) {
		return nil // Nothing was saved on it yet.
	}
	if err != nil {
		return err
	}
	defer board.Close()
	return do(board)
}
