package devicelink

import (
	"context"
	"crypto/subtle"
	"crypto/tls"
	"encoding/json"
	"errors"
	"net"
	"net/http"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/relay"
)

type (
	connKey struct{}
	peerKey struct{}
)

const (
	answerWait = 25 * time.Second
	seenFor    = 45 * time.Second
)

var errStranger = errors.New("unknown device")

// greet separates links, which name serverName, from clients that share a
// token. A link always presents a certificate, and an unknown one gets in only
// while an invitation or its answer is open.
func (n *Node) greet(hello *tls.ClientHelloInfo) (*tls.Config, error) {
	base := &tls.Config{MinVersion: tls.VersionTLS13, Certificates: n.identity.Certificates}
	if hello.ServerName != serverName {
		// The shared token has to work without pairing, so it stays off the
		// open Internet.
		if relay.Carries(hello.Conn) {
			return nil, errStranger
		}
		n.mu.Lock()
		defer n.mu.Unlock()
		if n.legacy == nil {
			return nil, errStranger
		}
		base.NextProtos = []string{"http/1.1"}
		return base, nil
	}
	base.NextProtos = []string{"h2"}
	base.ClientAuth = tls.RequireAnyClientCert
	base.VerifyConnection = func(cs tls.ConnectionState) error {
		n.mu.Lock()
		defer n.mu.Unlock()
		id := digest(cs)
		n.expireLocked(time.Now())
		if n.peers[id] != nil || n.requests[id] != nil || len(n.invites) > 0 {
			return nil
		}
		return errStranger
	}
	return base, nil
}

func (n *Node) track(c net.Conn, state http.ConnState) {
	if state == http.StateClosed || state == http.StateHijacked {
		n.mu.Lock()
		delete(n.conns, c)
		n.mu.Unlock()
	}
}

// Peer returns the paired device that sent a request.
func Peer(r *http.Request) (Device, Grants, bool) {
	p, ok := r.Context().Value(peerKey{}).(peer)
	return p.Device, p.Grants, ok
}

func (n *Node) routes() http.Handler {
	link := http.NewServeMux()
	link.HandleFunc("POST /link/v1/enrol", n.enrol)
	link.HandleFunc("GET /link/v1/enrol", n.awaitAnswer)
	link.HandleFunc("GET /link/v1/hello", n.paired(func(w http.ResponseWriter, r *http.Request) {
		_, grants, _ := Peer(r)
		n.mu.Lock()
		port, route := n.port, n.routeLocked()
		n.mu.Unlock()
		reply(w, http.StatusOK, welcome{Device: n.Self(), Grants: grants, Addresses: candidates(port), Relay: route})
	}))
	link.HandleFunc("POST /link/v1/presence", n.paired(n.presence))
	link.HandleFunc("/v1/", n.paired(func(w http.ResponseWriter, r *http.Request) {
		n.mu.Lock()
		replica := n.replica
		n.mu.Unlock()
		if _, grants, _ := Peer(r); !grants.Sync || replica == nil {
			w.WriteHeader(http.StatusForbidden)
			return
		}
		replica.ServeHTTP(w, r)
	}))
	for _, h := range n.handlers {
		link.HandleFunc(h.pattern, n.paired(func(w http.ResponseWriter, r *http.Request) {
			if _, grants, _ := Peer(r); !h.allow(grants) {
				w.WriteHeader(http.StatusForbidden)
				return
			}
			h.serve(w, r)
		}))
	}
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store")
		if r.TLS.ServerName == serverName {
			link.ServeHTTP(w, r)
			return
		}
		n.mu.Lock()
		legacy := n.legacy
		n.mu.Unlock()
		if legacy == nil {
			w.WriteHeader(http.StatusForbidden)
			return
		}
		legacy.ServeHTTP(w, r)
	})
}

// paired admits only a device that is still paired when the request arrives.
func (n *Node) paired(next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		id := digest(*r.TLS)
		n.mu.Lock()
		p := n.peers[id]
		if p == nil {
			n.mu.Unlock()
			w.WriteHeader(http.StatusForbidden)
			return
		}
		if c, ok := r.Context().Value(connKey{}).(net.Conn); ok {
			n.conns[c] = id
			n.relayed[id] = relay.Carries(c)
		}
		seen := n.runs[id]
		current := seen.admit(r.Header.Get(runHeader))
		n.runs[id] = seen
		if !current {
			n.mu.Unlock()
			w.Header().Set(replacedHeader, "1")
			w.WriteHeader(http.StatusConflict)
			return
		}
		news := n.seenLocked(p)
		known := *p
		n.mu.Unlock()
		if news {
			n.changed()
		}
		next(w, r.WithContext(context.WithValue(r.Context(), peerKey{}, known)))
	}
}

// seenLocked notes a contact and says whether the device was offline before.
func (n *Node) seenLocked(p *peer) bool {
	now := time.Now()
	news := now.Sub(n.online[p.ID]) > seenFor || p.Refused
	n.online[p.ID], p.LastSeen, p.Refused = now, now.UnixMilli(), false
	return news
}

type enrolment struct {
	Code      string       `json:"code"`
	Name      string       `json:"name"`
	Platform  string       `json:"platform"`
	Addresses []string     `json:"addresses,omitempty"`
	Relay     *relay.Route `json:"relay,omitempty"`
}

type welcome struct {
	Device
	Grants    Grants       `json:"grants"`
	Addresses []string     `json:"addresses,omitempty"`
	Relay     *relay.Route `json:"relay,omitempty"`
}

func reply(w http.ResponseWriter, status int, body any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(body)
}

// enrol trades an invitation's code for a place in the owner's list.
func (n *Node) enrol(w http.ResponseWriter, r *http.Request) {
	var in enrolment
	if json.NewDecoder(http.MaxBytesReader(w, r.Body, 8<<10)).Decode(&in) != nil {
		w.WriteHeader(http.StatusBadRequest)
		return
	}
	id, now := digest(*r.TLS), time.Now()
	n.mu.Lock()
	n.expireLocked(now)
	used := ""
	for code := range n.invites {
		if subtle.ConstantTimeCompare([]byte(code), []byte(in.Code)) == 1 {
			used = code
		}
	}
	if used == "" || id == "" || id == n.id {
		n.mu.Unlock()
		w.WriteHeader(http.StatusForbidden)
		return
	}
	delete(n.invites, used)
	if old := n.requests[id]; old != nil && !old.accepted {
		close(old.answered)
	}
	n.requests[id] = &request{
		Device:    Device{ID: id, Name: label(in.Name), Platform: label(in.Platform)},
		addresses: usable(in.Addresses), relay: known(in.Relay), at: now, answered: make(chan struct{}),
	}
	n.mu.Unlock()
	n.changed()
	w.WriteHeader(http.StatusAccepted)
}

// awaitAnswer holds the reply until the owner answers, and sends 202 for the
// other device to ask again.
func (n *Node) awaitAnswer(w http.ResponseWriter, r *http.Request) {
	id := digest(*r.TLS)
	n.mu.Lock()
	waiting := n.requests[id]
	n.mu.Unlock()
	if waiting == nil {
		w.WriteHeader(http.StatusForbidden)
		return
	}
	timer := time.NewTimer(answerWait)
	defer timer.Stop()
	select {
	case <-r.Context().Done():
		return
	case <-timer.C:
		w.WriteHeader(http.StatusAccepted)
		return
	case <-waiting.answered:
	}
	n.mu.Lock()
	p := n.peers[id]
	accepted := waiting.accepted && p != nil
	port, route := n.port, n.routeLocked()
	var grants Grants
	if accepted {
		grants = p.Grants
	}
	n.mu.Unlock()
	if !accepted {
		w.WriteHeader(http.StatusForbidden)
		return
	}
	reply(w, http.StatusOK, welcome{Device: n.Self(), Grants: grants, Addresses: candidates(port), Relay: route})
}
