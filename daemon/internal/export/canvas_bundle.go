package export

import (
	"context"
	"io"

	"github.com/walkerkiller/coursive/daemon/internal/canvas"
)

// ExportCanvasBundle writes a canvas as a .coursive package. Without media,
// recordings are left out and their cards keep only their titles.
func (l *Service) ExportCanvasBundle(ctx context.Context, id string, withMedia bool, w io.Writer) (string, error) {
	return l.ExportCanvasBundleAt(ctx, id, withMedia, w, -1, "")
}

func (l *Service) ExportCanvasBundleAt(ctx context.Context, id string, withMedia bool, w io.Writer, revision int64, base string) (string, error) {
	snap, root, err := l.SnapshotBundle(ctx, id, withMedia)
	if err != nil {
		return "", err
	}
	defer root.Close()
	if (revision >= 0 && snap.Revision != revision) || (base != "" && snap.Base != base) {
		return "", canvas.ErrStudyConflict
	}
	return WriteBundle(ctx, w, snap.Title, snap.Json, snap.Files)
}
