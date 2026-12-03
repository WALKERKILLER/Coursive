package library

import (
	"context"
	"os"
	"path"
	"strings"

	"github.com/walkerkiller/coursive/daemon/internal/office"
)

// CanvasOriginal identifies an imported document inside the current library.
// Body is populated for old Office cards whose text was left in the original.
type CanvasOriginal struct {
	Source string  `json:"source"`
	Size   int64   `json:"size"`
	Body   *string `json:"body,omitempty"`
}

func (l *Library) CanvasCardOriginal(ctx context.Context, canvas, card string) (CanvasOriginal, error) {
	object, file, err := l.openCardOriginal(ctx, canvas, card)
	if err != nil {
		return CanvasOriginal{}, err
	}
	defer file.Close()
	stat, err := file.Stat()
	if err != nil {
		return CanvasOriginal{}, err
	}
	out := CanvasOriginal{Source: object.Source, Size: stat.Size()}
	if object.Generation == "office-original" && object.Text == "" {
		text, err := office.Read(ctx, file, strings.ToLower(path.Ext(object.Source)))
		if err != nil {
			return out, err
		}
		out.Body = &text
	}
	return out, nil
}

// Resolve only the stored card ID while holding the canvas lock. Parsing can
// continue on the same open file after a sync or a rename releases the lock.
func (l *Library) openCardOriginal(ctx context.Context, canvas, id string) (StudyObject, *os.File, error) {
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
	h, err := l.openCanvasLocked(ctx, canvas)
	if err != nil {
		return StudyObject{}, nil, err
	}
	defer h.Root.Close()
	d, err := h.document()
	if err != nil {
		return StudyObject{}, nil, err
	}
	i := cardIndex(d, id)
	if i < 0 {
		return StudyObject{}, nil, os.ErrNotExist
	}
	o := d.Objects[i]
	officeCard := o.Type == "markdown" && (o.Generation == "office-original" || o.Generation == "office-edited")
	if o.Type != "file" && !officeCard {
		return StudyObject{}, nil, os.ErrNotExist
	}
	if !strings.HasPrefix(o.Source, h.Dir+"/study-assets/") {
		return StudyObject{}, nil, ErrStudyInvalid
	}
	f, err := openStudySource(h.Root, h.Dir, o.Source)
	return o, f, err
}
