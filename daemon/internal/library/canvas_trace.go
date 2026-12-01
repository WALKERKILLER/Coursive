package library

import (
	"context"
	"slices"
	"strings"
)

// CanvasTrace is transient. Publishing it must never save the canvas or move its camera.
type CanvasTrace struct {
	CanvasID string `json:"canvas_id"`
	RunID    string `json:"run_id,omitempty"`
	Author   string `json:"author"`
	Tool     string `json:"tool"`
	State    string `json:"state"`
	ObjectID string `json:"object_id,omitempty"`
	Page     int    `json:"page,omitempty"`
	Label    string `json:"label,omitempty"`
}

func (l *Library) CheckCanvasTrace(ctx context.Context, id string, t CanvasTrace) (CanvasTrace, error) {
	if !slices.Contains([]string{"reading", "done"}, t.State) || strings.TrimSpace(t.Author) == "" || len(t.Author) > 120 ||
		!validStudyID(t.Tool) || t.RunID != "" && !validStudyID(t.RunID) || t.Page < 0 || t.Page > 5000 || len(t.Label) > 500 ||
		t.ObjectID != "" && !validStudyID(t.ObjectID) {
		return t, ErrStudyInvalid
	}
	h, err := l.resolveCanvas(ctx, id)
	if err != nil {
		return t, err
	}
	defer h.Root.Close()
	t.CanvasID = h.CanonicalID
	if t.ObjectID != "" {
		doc, err := readStudy(h.Root, h.Dir+"/study-canvas.json")
		if err != nil {
			return t, err
		}
		for _, c := range doc.Objects {
			if c.ID == t.ObjectID {
				return t, nil
			}
		}
		for _, c := range doc.PluginObjects {
			if c.ID == t.ObjectID {
				return t, nil
			}
		}
		return t, ErrStudyInvalid
	}
	return t, nil
}
