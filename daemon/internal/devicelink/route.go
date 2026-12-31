package devicelink

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"os"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/relay"
	"github.com/walkerkiller/coursive/daemon/internal/vault/filecommit"
)

// A relay is the way to a computer that others cannot dial. It carries the
// same TLS as a direct connection, so it is one more place to look for a
// device and nothing that needs trust. Protocol: docs/reference/relay-protocol.md

const (
	relayFile = "relay.json"
	relayWait = 15 * time.Second
	// relayDelay gives a direct connection the first chance.
	relayDelay = time.Second
	directFor  = 3 * time.Second // for one look for a direct path
)

// RelayProblem is why a relay cannot be used. The app has the words for it.
type RelayProblem string

const (
	RelayNeedsKey    RelayProblem = "no-key"
	RelayRefused     RelayProblem = "key"
	RelayAddress     RelayProblem = "address"
	RelayUnknown     RelayProblem = "not-a-relay"
	RelayUnreachable RelayProblem = "unreachable"
)

func (p RelayProblem) Error() string { return "relay: " + string(p) }

func relayProblem(err error) RelayProblem {
	switch {
	case errors.Is(err, relay.ErrKey):
		return RelayRefused
	case errors.Is(err, relay.ErrAddress):
		return RelayAddress
	case errors.Is(err, relay.ErrNoRelay):
		return RelayUnknown
	}
	return RelayUnreachable
}

// Relay is the relay that this computer uses, as its owner sees it. The key
// never leaves the daemon.
type Relay struct {
	URL string `json:"url"`
	// State is ready while other devices can come, connecting, or failed.
	State   string       `json:"state"`
	Problem RelayProblem `json:"problem"`
}

type relayConfig struct {
	URL string `json:"url"`
	// Sealed. The secret owns this computer's room at the relay.
	Key    string `json:"key"`
	Secret string `json:"secret"`
}

func (n *Node) loadRelay() (url, key, secret string, err error) {
	raw, err := n.data.ReadFile(relayFile)
	if errors.Is(err, os.ErrNotExist) {
		return "", "", "", nil
	}
	var c relayConfig
	if err != nil || json.Unmarshal(raw, &c) != nil {
		return "", "", "", errors.New("无法读取中继设置")
	}
	if key, err = n.Unseal(c.Key); err == nil {
		secret, err = n.Unseal(c.Secret)
	}
	return c.URL, key, secret, err
}

// UseRelay lets paired devices come through a relay. It connects first, so a
// wrong address or key is an answer and not a setting. An empty key keeps the
// one for the same address.
func (n *Node) UseRelay(ctx context.Context, address, key string) error {
	if !n.desktop {
		return ErrPlatform
	}
	url, err := relay.Address(address)
	if err != nil {
		return relayProblem(err)
	}
	n.relaying.Lock()
	defer n.relaying.Unlock()
	before, oldKey, secret, err := n.loadRelay()
	if err != nil || before != url {
		oldKey, secret = "", relay.NewSecret()
	}
	if key == "" {
		key = oldKey
	}
	if key == "" {
		return RelayNeedsKey
	}
	var c relayConfig
	if c.Key, err = n.Seal(key); err == nil {
		c.Secret, err = n.Seal(secret)
	}
	if err != nil {
		return err
	}
	// The same room, so the new connection takes the place of the old one.
	n.dropRelay()
	settled := make(chan struct{}, 1)
	l := relay.Listen(url, key, secret, func() {
		select {
		case settled <- struct{}{}:
		default:
		}
		n.changed()
	})
	timer := time.NewTimer(relayWait)
	defer timer.Stop()
	for ready := false; !ready; {
		select {
		case <-ctx.Done():
			err = ctx.Err()
		case <-timer.C:
			err = RelayUnreachable
		case <-settled:
			if ready, err = l.Status(); err != nil {
				err = relayProblem(err)
			}
		}
		if err != nil {
			_ = l.Close()
			n.resumeRelay()
			return err
		}
	}
	c.URL = url
	raw, err := json.Marshal(c)
	if err == nil {
		err = filecommit.Replace(n.data, relayFile, bytes.NewReader(raw), 0o600)
	}
	if err != nil {
		_ = l.Close()
		n.resumeRelay()
		return err
	}
	n.mu.Lock()
	n.relay = l
	n.mu.Unlock()
	if err = n.Listen(); err != nil {
		return err
	}
	n.serveRelay()
	n.changed()
	return nil
}

// ForgetRelay ends connections through the relay and removes its key.
func (n *Node) ForgetRelay() error {
	n.relaying.Lock()
	defer n.relaying.Unlock()
	if err := n.data.Remove(relayFile); err != nil && !errors.Is(err, os.ErrNotExist) {
		return err
	}
	n.dropRelay()
	n.mu.Lock()
	var open []interface{ Close() error }
	for c := range n.conns {
		if relay.Carries(c) {
			open = append(open, c)
		}
	}
	n.mu.Unlock()
	for _, c := range open {
		_ = c.Close()
	}
	n.changed()
	return nil
}

func (n *Node) dropRelay() {
	n.mu.Lock()
	l := n.relay
	n.relay = nil
	n.mu.Unlock()
	if l != nil {
		_ = l.Close()
	}
}

// resumeRelay returns to the relay that is saved, if any.
func (n *Node) resumeRelay() {
	url, key, secret, err := n.loadRelay()
	if err != nil || url == "" {
		return
	}
	n.mu.Lock()
	if n.relay == nil && n.server != nil {
		n.relay = relay.Listen(url, key, secret, n.changed)
	}
	n.mu.Unlock()
	n.serveRelay()
}

// serveRelay answers devices that come through the relay like all others.
func (n *Node) serveRelay() {
	n.mu.Lock()
	server, l := n.server, n.relay
	fresh := l != nil && server != nil && n.served != l
	if fresh {
		n.served = l
	}
	n.mu.Unlock()
	if fresh {
		go func() { _ = server.ServeTLS(l, "", "") }()
	}
}

// routeLocked is where paired devices can meet this one, or nil.
func (n *Node) routeLocked() *relay.Route {
	if n.relay == nil {
		return nil
	}
	r := n.relay.Route()
	return &r
}

func (n *Node) relayLocked() *Relay {
	if n.relay == nil {
		return nil
	}
	out := Relay{URL: n.relay.Route().URL, State: "connecting"}
	if ready, err := n.relay.Status(); ready {
		out.State = "ready"
	} else if err != nil {
		out.State, out.Problem = "failed", relayProblem(err)
	}
	return &out
}

// known drops a route that cannot be used. It comes from another device.
func known(r *relay.Route) *relay.Route {
	if r == nil || !r.Valid() {
		return nil
	}
	return r
}

func sameRoute(a, b *relay.Route) bool {
	return a == b || a != nil && b != nil && *a == *b
}
