package canvas

import (
	"path"
	"strings"

	"github.com/walkerkiller/coursive/daemon/internal/mineru"
)

// PDFOrigin describes a range on the original, independent of the editable
// Markdown and its ordinary, individually navigable source anchors.
type PDFOrigin struct {
	ObjectID   string `json:"objectId"`
	Source     string `json:"source"`
	First      int    `json:"first_page"`
	Last       int    `json:"last_page"`
	SpaceID    string `json:"spaceId,omitempty"`
	MaterialID string `json:"materialId,omitempty"`
	CanvasID   string `json:"canvasId,omitempty"`
}

func (a PDFOrigin) Valid() bool {
	return ValidStudyID(a.ObjectID) && len(a.Source) <= 1000 && strings.EqualFold(path.Ext(a.Source), ".pdf") &&
		path.Clean(a.Source) == a.Source && !strings.ContainsAny(a.Source, "\\:\x00") && !strings.HasPrefix(a.Source, "/") && !strings.HasPrefix(a.Source, "../") &&
		a.First > 0 && a.Last >= a.First && a.Last <= 5000
}

// CheckParseRange bounds a conversion job, independent of the page index
// stored on a saved card. A local-only job uses the standard limit.
func (a PDFOrigin) CheckParseRange(mode string) error {
	if !a.Valid() {
		return ErrStudyInvalid
	}
	limit := mineru.MaxPages
	switch mode {
	case "flash":
		limit = mineru.FlashMaxPages
	case "precise", "":
	default:
		return ErrStudyInvalid
	}
	if a.Last-a.First+1 > limit {
		return ErrStudyLimit
	}
	return nil
}
