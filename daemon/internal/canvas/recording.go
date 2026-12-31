package canvas

import (
	"context"
	"os"

	"github.com/walkerkiller/coursive/daemon/internal/store"
	"github.com/walkerkiller/coursive/daemon/internal/vault"
)

// OpenRecording opens a finished lecture recording kept outside the library.
// A missing drive and a replaced file both read as absent.
func (l *Service) OpenRecording(ctx context.Context, lecture string) (*os.File, store.Recording, error) {
	r, err := l.Store.Recording(ctx, lecture)
	if err != nil || r.Size == 0 {
		return nil, r, os.ErrNotExist
	}
	f, err := vault.OpenExternalFile(r.Path)
	if err != nil {
		return nil, r, os.ErrNotExist
	}
	if info, err := f.Stat(); err != nil || info.Size() != r.Size {
		f.Close()
		return nil, r, os.ErrNotExist
	}
	return f, r, nil
}
