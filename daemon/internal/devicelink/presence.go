package devicelink

import (
	"context"
	"encoding/hex"
	"encoding/json"
	"errors"
	"math"
	"net/http"
	"slices"
	"sync"
	"time"
)

const (
	// placeLife is how long the place where a learner stopped stays useful.
	placeLife  = 12 * time.Hour
	placeLimit = 1500 * time.Millisecond
	// MaxTips bounds the changes that a place can name.
	MaxTips = 64
)

// Place is where the learner last was on a device. It names things and never
// carries their titles or text. It stays in memory and leaves no trace in
// files, logs or sync.
type Place struct {
	Lecture  string    `json:"lecture_id,omitempty"`
	Position int64     `json:"position_ms,omitempty"`
	Canvas   string    `json:"canvas_id,omitempty"`
	Viewport []float64 `json:"viewport,omitempty"`
	// Tips are the newest changes of the canvas on that device.
	Tips []string `json:"tips,omitempty"`
	// Age replaces a time, because the clocks of two devices differ.
	Age int64 `json:"age_ms"`
}

type heldPlace struct {
	Place
	at time.Time
}

type exchange struct {
	Place *Place `json:"place"`
}

func (p *Place) valid() bool {
	for _, id := range []string{p.Lecture, p.Canvas} {
		if len(id) > 256 {
			return false
		}
	}
	for _, tip := range p.Tips {
		if raw, err := hex.DecodeString(tip); err != nil || len(raw) != 32 {
			return false
		}
	}
	if p.Viewport != nil && (len(p.Viewport) != 4 || p.Viewport[2] <= 0 || p.Viewport[3] <= 0) {
		return false
	}
	for _, n := range p.Viewport {
		if math.IsNaN(n) || math.Abs(n) > 1e12 {
			return false
		}
	}
	return (p.Lecture != "" || p.Canvas != "") && p.Position >= 0 && p.Age >= 0 && len(p.Tips) <= MaxTips
}

func (p *Place) sameTarget(o *Place) bool {
	return p.Canvas == o.Canvas && (p.Canvas != "" || p.Lecture == o.Lecture)
}

// place is what a peer may know about this device now.
func (n *Node) place(id string) exchange {
	n.mu.Lock()
	p := n.peers[id]
	allowed := p != nil && p.Grants.Presence
	n.mu.Unlock()
	if !allowed || n.Here == nil {
		return exchange{}
	}
	here := n.Here()
	if here == nil || here.Age > placeLife.Milliseconds() || !here.valid() {
		return exchange{}
	}
	return exchange{here}
}

// hold keeps the place of a peer, or forgets it when the peer shares none.
func (n *Node) hold(id string, in exchange) {
	if in.Place != nil && (!in.Place.valid() || in.Place.Age > placeLife.Milliseconds()) {
		in.Place = nil
	}
	n.mu.Lock()
	old, had := n.places[id]
	switch {
	case n.peers[id] == nil || in.Place == nil:
		delete(n.places, id)
	default:
		n.places[id] = heldPlace{*in.Place, time.Now().Add(-time.Duration(in.Place.Age) * time.Millisecond)}
	}
	now, has := n.places[id]
	news := had != has || has && !now.sameTarget(&old.Place)
	n.mu.Unlock()
	if news && n.Elsewhere != nil {
		n.Elsewhere()
	}
}

// presence answers a peer's place with this device's own.
func (n *Node) presence(w http.ResponseWriter, r *http.Request) {
	var in exchange
	if json.NewDecoder(http.MaxBytesReader(w, r.Body, 16<<10)).Decode(&in) != nil {
		w.WriteHeader(http.StatusBadRequest)
		return
	}
	from, _, _ := Peer(r)
	n.hold(from.ID, in)
	reply(w, http.StatusOK, n.place(from.ID))
}

// meet trades places with one peer.
func (n *Node) meet(ctx context.Context, id string) error {
	t, err := n.Transport(id)
	if err != nil {
		return err
	}
	ctx, cancel := context.WithTimeout(ctx, placeLimit)
	defer cancel()
	var in exchange
	status, err := call(ctx, t, http.MethodPost, "/link/v1/presence", n.place(id), &in)
	if err != nil {
		return err
	}
	if status != http.StatusOK { // A version without presence.
		return errors.New(http.StatusText(status))
	}
	n.hold(id, in)
	return nil
}

// Meet trades places with every device in reach, so that Places is current.
func (n *Node) Meet(ctx context.Context) {
	n.mu.Lock()
	var near []string
	for id, p := range n.peers {
		if _, online := n.online[id]; online && len(p.Addresses) > 0 && !p.Refused {
			near = append(near, id)
		}
	}
	n.mu.Unlock()
	var calls sync.WaitGroup
	for _, id := range near {
		calls.Go(func() { _ = n.meet(ctx, id) })
	}
	calls.Wait()
}

// Moved tells the devices in reach soon that the learner went somewhere else.
func (n *Node) Moved() { n.moved.Store(true) }

// Elsewhere is the last place on one other device.
type Elsewhere struct {
	Device
	// Syncs says whether that device reads this one's library.
	Syncs bool
	Place
}

// Places lists where the learner was on other devices, the latest first.
func (n *Node) Places() []Elsewhere {
	n.mu.Lock()
	defer n.mu.Unlock()
	out := []Elsewhere{}
	for id, held := range n.places {
		age := time.Since(held.at)
		if age > placeLife {
			delete(n.places, id)
			continue
		}
		p := n.peers[id]
		held.Age = age.Milliseconds()
		out = append(out, Elsewhere{p.Device, p.Grants.Sync, held.Place})
	}
	slices.SortFunc(out, func(a, b Elsewhere) int { return int(a.Age - b.Age) })
	return out
}
