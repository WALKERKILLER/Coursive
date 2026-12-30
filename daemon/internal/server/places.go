package server

import (
	"context"
	"net/http"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/devicelink"
)

// Where the learner last was, traded with their other devices.
// Contract: docs/specs/0060-device-links.md

// placeElsewhere offers to continue what another device has open.
type placeElsewhere struct {
	Device   string `json:"device_id"`
	Name     string `json:"device_name"`
	Platform string `json:"platform"`
	// Title is empty while the lecture or canvas is not on this device yet.
	Title    string    `json:"title"`
	Lecture  string    `json:"lecture_id,omitempty"`
	Position int64     `json:"position_ms"`
	Canvas   string    `json:"canvas_id,omitempty"`
	Viewport []float64 `json:"viewport,omitempty"`
	Age      int64     `json:"age_ms"`
	// Arrived says whether this device has the version last seen there.
	Arrived bool `json:"arrived"`
}

type placesElsewhere struct {
	Places []placeElsewhere `json:"places"`
}

// Here is where the learner last was on this device.
func (s *Server) Here() *devicelink.Place {
	last := s.views.lastView()
	if last.at.IsZero() {
		return nil
	}
	p := &devicelink.Place{Lecture: last.Lecture, Canvas: last.Canvas, Age: time.Since(last.at).Milliseconds()}
	if last.Canvas == "" {
		if last.Player != nil && last.Player.Lecture == last.Lecture {
			p.Position = last.Player.Position
		}
		return p
	}
	p.Viewport = last.Viewport
	// Without them the other device cannot wait, but it can still open the canvas.
	if tips, err := s.Lib.Boards.CanvasTips(s.Ctx, last.Canvas); err == nil && len(tips) <= devicelink.MaxTips {
		p.Tips = tips
	}
	return p
}

// placesElsewhere lists what other devices had open after this one was last
// used, because an older place is not where the learner left off.
func (s *Server) placesElsewhere(n *devicelink.Node, r *http.Request) (any, error) {
	n.Meet(r.Context())
	last, syncing := s.views.lastView(), s.Data.Status().Peer
	out := placesElsewhere{Places: []placeElsewhere{}}
	for _, p := range n.Places() {
		if !last.at.IsZero() && time.Since(last.at).Milliseconds() <= p.Age {
			continue
		}
		one := placeElsewhere{
			Device: p.ID, Name: p.Name, Platform: p.Platform, Lecture: p.Lecture, Position: p.Position,
			Canvas: p.Canvas, Viewport: p.Viewport, Age: p.Age,
		}
		known := s.findPlace(r.Context(), &one, p.Tips)
		if known || p.Syncs || syncing == p.ID {
			out.Places = append(out.Places, one)
		}
	}
	return out, nil
}

// findPlace looks the place up in this library.
func (s *Server) findPlace(ctx context.Context, p *placeElsewhere, tips []string) bool {
	if p.Canvas == "" {
		lecture, err := s.St.Lecture(ctx, p.Lecture)
		p.Title, p.Arrived = lecture.Title, err == nil
		return err == nil
	}
	canvas, err := s.Lib.Boards.CanvasSummaryOf(ctx, p.Canvas)
	if err != nil {
		return false
	}
	p.Title = canvas.Title
	p.Arrived, err = s.Lib.Boards.CanvasShows(ctx, p.Canvas, tips)
	p.Arrived = p.Arrived && err == nil
	return true
}
