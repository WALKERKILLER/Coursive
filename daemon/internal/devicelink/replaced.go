package devicelink

import (
	"crypto/rand"
	"errors"
	"net/http"
	"slices"
)

// A copied data directory is a second device with the same identity. Each
// start gets its own run ID, which every request to a peer carries. The peer
// serves the newest run and turns earlier ones away. A run that comes back
// after a newer one is a copy that still works, not a restart.
const (
	runHeader      = "X-Coursive-Run"
	replacedHeader = "X-Coursive-Replaced"
	maxRuns        = 16
)

var ErrReplaced = errors.New("另一份副本正在使用这台设备的身份，请在「我的设备」中选择使用哪一份")

// runs are the starts of one peer that this device has seen, newest last.
type runs []string

// admit reports whether a run is still the peer's current one.
func (r *runs) admit(run string) bool {
	if run == "" || len(run) > 64 { // An app from before run IDs.
		return run == ""
	}
	i := slices.Index(*r, run)
	if i < 0 {
		*r = append((*r)[max(0, len(*r)-maxRuns+1):], run)
		return true
	}
	return i == len(*r)-1
}

func newRun() string { return rand.Text() }

// replacedBy notes that a peer now serves a copy of this device. An answer to
// an earlier run says nothing about the current one.
func (n *Node) replacedBy(id, run string) bool {
	n.mu.Lock()
	news := n.run == run && n.peers[id] != nil && !n.replaced[id]
	if news {
		n.replaced[id] = true
		delete(n.online, id)
	}
	current := n.run == run
	n.mu.Unlock()
	if news {
		n.changed()
	}
	return current
}

// Claim makes this copy the one that peers serve. The others are turned away
// the next time they call.
func (n *Node) Claim() {
	n.mu.Lock()
	n.run = newRun()
	clear(n.replaced)
	n.mu.Unlock()
	n.Wake()
	n.changed()
}

// send adds the run to a request and stops one that a copy has taken over.
func (n *Node) send(id string, next http.RoundTripper, r *http.Request) (*http.Response, error) {
	n.mu.Lock()
	run, replaced := n.run, n.replaced[id]
	n.mu.Unlock()
	if replaced {
		if r.Body != nil {
			_ = r.Body.Close()
		}
		return nil, ErrReplaced
	}
	r = r.Clone(r.Context())
	r.Header.Set(runHeader, run)
	resp, err := next.RoundTrip(r)
	if err != nil || resp.Header.Get(replacedHeader) == "" {
		return resp, err
	}
	_ = resp.Body.Close()
	if n.replacedBy(id, run) {
		return nil, ErrReplaced
	}
	return nil, ErrUnreachable // Claimed meanwhile. The next request gets through.
}
