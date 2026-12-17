package library

import (
	"context"
	"errors"
	"os"

	"github.com/walkerkiller/coursive/daemon/internal/canvas"
)

func (l *Library) CanvasManifest(ctx context.Context, id string, v *ManifestViewport, limit int) (CanvasManifest, error) {
	if (v != nil && !v.Valid()) || limit < 1024 || limit > 8192 {
		return CanvasManifest{}, ErrStudyInvalid
	}
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return CanvasManifest{}, err
	}
	defer root.Close()
	l.entities.Lock()
	ref, err := l.canvasRefLocked(ctx, root, id)
	var doc StudyDocument
	var folder *os.Root
	if err == nil {
		doc, err = canvas.ReadStudy(root, ref.dir)
	}
	if err == nil {
		folder, _, err = l.openCanvasFolderRoot(ctx, id, false)
		if errors.Is(err, os.ErrNotExist) {
			err = nil
		}
	}
	l.entities.Unlock()
	if err != nil {
		return CanvasManifest{}, err
	}
	var names []string
	var more bool
	if folder != nil {
		defer folder.Close()
		names, more, err = canvas.ManifestFiles(ctx, folder)
		if err != nil {
			return CanvasManifest{}, err
		}
	}
	return canvas.ProjectManifest(ref.id, ref.course, ref.title, doc, v, names, more, limit)
}
