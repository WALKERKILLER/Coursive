package server

import (
	"math"
	"strings"

	"github.com/walkerkiller/coursive/daemon/internal/library"
)

type inkBox struct {
	X      float64 `json:"x"`
	Y      float64 `json:"y"`
	Width  float64 `json:"width"`
	Height float64 `json:"height"`
	Layer  string  `json:"layer"`
}

func (b inkBox) union(v inkBox) inkBox {
	x, y := min(b.X, v.X), min(b.Y, v.Y)
	return inkBox{x, y, max(b.X+b.Width, v.X+v.Width) - x, max(b.Y+b.Height, v.Y+v.Height) - y, b.Layer}
}

type deskVisibility struct {
	layers map[string]bool
	cards  map[string]library.StudyObject
}

func visibleDesk(d library.StudyDocument) deskVisibility {
	v := deskVisibility{map[string]bool{}, map[string]library.StudyObject{}}
	for _, l := range d.Layers {
		v.layers[l.ID] = l.Visible
	}
	for _, o := range d.Objects {
		if v.layers[o.Layer] {
			v.cards[o.ID] = o
		}
	}
	return v
}
func (v deskVisibility) stroke(s library.StudyStroke) bool {
	if !v.layers[s.Layer] || len(s.Points) == 0 {
		return false
	}
	if s.Anchor == "" {
		return true
	}
	c, ok := v.cards[s.Anchor]
	return ok && !c.Collapsed && (s.Page == 0 || s.Page == c.Page)
}

// Merge nearby strokes on each visible layer. At the cap, fold further strokes
// into the nearest box of that layer, preserving a conservative avoidance area.
func deskInkBounds(d library.StudyDocument) []inkBox {
	v := visibleDesk(d)
	out := []inkBox{}
	for _, s := range d.Strokes {
		if !v.stroke(s) {
			continue
		}
		left, right := s.Points[0][0], s.Points[0][0]
		top, bottom := s.Points[0][1], s.Points[0][1]
		for _, p := range s.Points[1:] {
			left = min(left, p[0])
			right = max(right, p[0])
			top = min(top, p[1])
			bottom = max(bottom, p[1])
		}
		b := inkBox{left - s.Width, top - s.Width, right - left + 2*s.Width, bottom - top + 2*s.Width, s.Layer}
		closest, dist := -1, math.Inf(1)
		for i := 0; i < len(out); i++ {
			o := out[i]
			if o.Layer != b.Layer {
				continue
			}
			dx := max(0, o.X-b.X-b.Width, b.X-o.X-o.Width)
			dy := max(0, o.Y-b.Y-b.Height, b.Y-o.Y-o.Height)
			gap := math.Hypot(dx, dy)
			if gap < dist {
				closest, dist = i, gap
			}
		}
		if closest >= 0 && (dist <= 24 || len(out) >= 128) {
			out[closest] = out[closest].union(b)
		} else {
			out = append(out, b)
		}
	}
	return out
}

func deskAnnotations(d library.StudyDocument) []map[string]any {
	v := visibleDesk(d)
	out := []map[string]any{}
	for _, c := range d.Objects {
		if !v.layers[c.Layer] {
			continue
		}
		kind := ""
		switch {
		case c.Type == "text" && c.Generation == "markdown-annotation":
			kind = "passageNote"
		case c.Type == "text" && strings.HasPrefix(c.Generation, "canvas-turn:"), c.Type == "conversation" && (c.Generation == "markdown-aside" || c.Generation == "selection-aside"):
			kind = "derivedAsideCard"
		}
		if kind == "" {
			continue
		}
		anchors := []map[string]any{}
		for _, a := range c.Sources {
			source, ok := v.cards[a.ObjectID]
			state := "unavailable"
			if ok {
				state = "linked"
				if a.Quote != "" && source.Text != "" && !strings.Contains(source.Text, a.Quote) {
					state = "changed"
				}
			}
			anchors = append(anchors, map[string]any{"id": a.ID, "object_id": a.ObjectID, "kind": a.Kind, "page": a.Page, "start": a.Start, "end": a.End, "status": state, "quote": a.Quote})
		}
		out = append(out, map[string]any{"card_id": c.ID, "kind": kind, "text": c.Text, "anchors": anchors, "highlight": kind == "passageNote"})
	}
	for _, s := range d.Strokes {
		if v.stroke(s) && s.Tool == "highlighter" {
			status := "canvas"
			if s.Anchor != "" {
				status = "linked"
			}
			out = append(out, map[string]any{"kind": "highlight", "id": s.ID, "card_id": s.Anchor, "page": s.Page, "layer": s.Layer, "status": status})
		}
	}
	return out
}
