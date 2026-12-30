package server

import (
	"context"
	"crypto/rand"
	"net/http"
	"reflect"
	"regexp"
	"slices"
	"sync"
	"time"
)

const (
	uiViewLease = 45 * time.Second
	maxUIViews  = 16
)

var (
	uiViewID   = regexp.MustCompile(`^[0-9a-f]{32}$`)
	uiPageName = regexp.MustCompile(`^[a-z][a-z_]{0,31}$`)
)

// uiView is what one window shows. It names things and never carries their
// text, handwriting or a typed value (docs/specs/0061-capability-gateway.md).
type uiView struct {
	Page       string   `json:"page"`
	Foreground bool     `json:"foreground"`
	Course     string   `json:"course_id,omitempty"`
	Lecture    string   `json:"lecture_id,omitempty"`
	Note       string   `json:"note_id,omitempty"`
	Canvas     string   `json:"canvas_id,omitempty"`
	Cards      []string `json:"selected_cards,omitempty"`
	// Strokes counts the selected handwriting, which has no other identity.
	Strokes  int         `json:"selected_strokes,omitempty"`
	Document *uiDocument `json:"document,omitempty"`
	Viewport []float64   `json:"viewport,omitempty"`
	Player   *uiPlayer   `json:"player,omitempty"`
}

// uiDocument is the paged document in front of the learner.
type uiDocument struct {
	Card string `json:"card_id"`
	Page int    `json:"page"`
}

type uiPlayer struct {
	Lecture  string `json:"lecture_id"`
	Position int64  `json:"position_ms"`
	Playing  bool   `json:"playing"`
}

func (v uiView) valid() bool {
	for _, id := range append([]string{v.Course, v.Lecture, v.Note, v.Canvas}, v.Cards...) {
		if len(id) > 256 {
			return false
		}
	}
	if d := v.Document; d != nil && (d.Card == "" || len(d.Card) > 256 || d.Page < 1) {
		return false
	}
	if p := v.Player; p != nil && (p.Lecture == "" || len(p.Lecture) > 256 || p.Position < 0) {
		return false
	}
	return uiPageName.MatchString(v.Page) && len(v.Cards) <= 64 && v.Strokes >= 0 &&
		(v.Viewport == nil || validDeskRect(v.Viewport))
}

// sameTarget reports whether "this page" and "this card" still mean the same
// thing. Panning, playback time and focus do not change that.
func (v uiView) sameTarget(o uiView) bool {
	document := func(d *uiDocument) uiDocument {
		if d == nil {
			return uiDocument{}
		}
		return *d
	}
	return v.Page == o.Page && v.Course == o.Course && v.Lecture == o.Lecture && v.Note == o.Note &&
		v.Canvas == o.Canvas && v.Strokes == o.Strokes && slices.Equal(v.Cards, o.Cards) &&
		document(v.Document) == document(o.Document)
}

// uiLease answers a report with the epoch of the reported view.
type uiLease struct {
	Epoch string `json:"epoch"`
}

type leasedView struct {
	uiView
	Epoch string `json:"epoch"`
	id    string
	until time.Time
}

// uiViews holds the leased views of this device's windows, in memory only.
type uiViews struct {
	mu    sync.Mutex
	items map[string]leasedView
	last  lastView
}

// lastView is the lecture or canvas the learner last had in front of them.
type lastView struct {
	uiView
	at time.Time
}

func (u *uiViews) report(id string, v uiView, now time.Time) (leasedView, error) {
	u.mu.Lock()
	defer u.mu.Unlock()
	u.expire(now)
	current, ok := u.items[id]
	if !ok && len(u.items) >= maxUIViews {
		return leasedView{}, apiError{429, "打开的窗口过多"}
	}
	if u.items == nil {
		u.items = make(map[string]leasedView)
	}
	if !ok || !current.sameTarget(v) {
		current.Epoch = rand.Text()
	}
	// A renewal of an unchanged view says nothing about where the learner is.
	if v.Foreground && (v.Canvas != "" || v.Lecture != "") && !reflect.DeepEqual(current.uiView, v) {
		u.last = lastView{v, now}
	}
	current.id, current.uiView, current.until = id, v, now.Add(uiViewLease)
	u.items[id] = current
	return current, nil
}

// worked notes an edit, which can keep the learner in one place for long.
func (u *uiViews) worked(canvas string, now time.Time) {
	u.mu.Lock()
	defer u.mu.Unlock()
	if u.last.Canvas == canvas {
		u.last.at = now
	}
}

func (u *uiViews) lastView() lastView {
	u.mu.Lock()
	defer u.mu.Unlock()
	return u.last
}

func (u *uiViews) expire(now time.Time) {
	for id, v := range u.items {
		if !now.Before(v.until) {
			delete(u.items, id)
		}
	}
}

type uiSnapshot struct {
	// State is stale when the view the caller last saw is gone. Views then
	// holds what is shown now.
	State string       `json:"state"`
	Views []leasedView `json:"views"`
}

// snapshot returns the views that allow accepts, the foreground one first.
func (u *uiViews) snapshot(epoch string, now time.Time, allow func(*uiView) bool) uiSnapshot {
	u.mu.Lock()
	defer u.mu.Unlock()
	u.expire(now)
	out := uiSnapshot{State: "done", Views: []leasedView{}}
	seen := epoch == ""
	for _, v := range u.items {
		if allow != nil && !allow(&v.uiView) {
			continue
		}
		seen = seen || v.Epoch == epoch
		out.Views = append(out.Views, v)
	}
	if !seen {
		out.State = "stale"
	}
	slices.SortFunc(out.Views, func(a, b leasedView) int {
		if a.Foreground != b.Foreground {
			if a.Foreground {
				return -1
			}
			return 1
		}
		return b.until.Compare(a.until)
	})
	return out
}

// reportView renews the lease of one window of the app.
func (s *Server) reportView(w http.ResponseWriter, r *http.Request) (any, error) {
	id := r.PathValue("view")
	if !uiViewID.MatchString(id) {
		return nil, badRequest("无效的窗口")
	}
	var v uiView
	if err := deskBodyLimit(w, r, &v, 32<<10); err != nil {
		return nil, err
	}
	if !v.valid() {
		return nil, badRequest("无效的窗口状态")
	}
	before := s.views.lastView()
	leased, err := s.views.report(id, v, time.Now())
	if err != nil {
		return nil, err
	}
	if s.Data != nil && s.Data.Link != nil {
		// Leaving a page passes on where it was left.
		if last := s.views.lastView(); !last.sameTarget(before.uiView) || !v.Foreground {
			s.Data.Link.Moved()
		}
	}
	return uiLease{leased.Epoch}, nil
}

func (s *Server) uiSnapshot(_ http.ResponseWriter, r *http.Request) (any, error) {
	return s.views.snapshot(r.URL.Query().Get("epoch"), time.Now(), nil), nil
}

// externalSnapshot is called with bridge.mu held. An external client learns
// about a window only while it shows a canvas this client may read.
func (s *Server) externalSnapshot(w http.ResponseWriter, r *http.Request, g appGrant) (any, error) {
	var q struct {
		Epoch string `json:"expected_epoch"`
	}
	if err := deskBody(w, r, &q); err != nil {
		return nil, err
	}
	return s.views.snapshot(q.Epoch, time.Now(), s.externalView(r.Context(), g)), nil
}

// externalView accepts what an external client may see and clears the rest of
// it. The returned function is called with bridge.mu held.
func (s *Server) externalView(ctx context.Context, g appGrant) func(*uiView) bool {
	return func(v *uiView) bool {
		if !s.mayReadCanvas(ctx, g, v.Canvas) {
			return false
		}
		v.Note = ""
		if v.Player != nil && v.Player.Lecture != v.Lecture {
			v.Player = nil
		}
		return true
	}
}

// mayReadCanvas is called with bridge.mu held. It never widens the grant.
func (s *Server) mayReadCanvas(ctx context.Context, g appGrant, canvas string) bool {
	if canvas == "" {
		return false
	}
	if g.View != "" {
		return g.Canvas == canvas && g.Caps&workspaceContent != 0
	}
	if s.trustedDeskTarget(ctx, canvas) {
		return true
	}
	epoch, now := s.activeDesk().epoch, time.Now()
	for _, held := range s.bridge.grants {
		if held.Session == g.Session && held.View != "" && held.View == epoch && held.Canvas == canvas &&
			held.Caps&workspaceContent != 0 && now.Before(held.Until) {
			return true
		}
	}
	return false
}
