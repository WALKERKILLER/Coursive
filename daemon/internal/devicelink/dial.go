package devicelink

import (
	"bytes"
	"context"
	"crypto/tls"
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/http"
	"slices"
	"strings"
	"sync"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/cloudsync"
)

const (
	origin       = "https://" + serverName
	dialSpacing  = 100 * time.Millisecond
	dialLimit    = 8 * time.Second
	helloLimit   = 10 * time.Second
	probeOnline  = 20 * time.Second
	probeSlowest = time.Minute
	lookEvery    = 5 * time.Second  // for another network
	napping      = 25 * time.Second // longer than one round of attempts
	maxAnswer    = 2 << 20
)

var ErrUnreachable = errors.New("暂时找不到这台设备，请确认两台设备在同一网络且 Coursive 已打开")

// race tries every address at once, a little apart, and keeps the first that
// answers with the expected certificate. Another machine may have taken an
// address, so a connection alone proves nothing.
func (n *Node) race(ctx context.Context, addresses []string, config *tls.Config) (net.Conn, string, error) {
	ctx, cancel := context.WithTimeout(ctx, dialLimit)
	defer cancel()
	type result struct {
		conn    *tls.Conn
		address string
		err     error
	}
	results := make(chan result, len(addresses))
	for i, address := range addresses {
		go func() {
			select {
			case <-time.After(time.Duration(i) * dialSpacing):
			case <-ctx.Done():
				results <- result{err: ctx.Err()}
				return
			}
			dialer := tls.Dialer{NetDialer: &net.Dialer{KeepAlive: 15 * time.Second}, Config: config}
			conn, err := dialer.DialContext(ctx, "tcp", address)
			if err != nil {
				results <- result{err: err}
				return
			}
			results <- result{conn.(*tls.Conn), address, nil}
		}()
	}
	var failed error
	for i := range addresses {
		r := <-results
		if r.err != nil {
			failed = errors.Join(failed, r.err)
			continue
		}
		go func() {
			for range len(addresses) - i - 1 {
				if late := <-results; late.conn != nil {
					_ = late.conn.Close()
				}
			}
		}()
		return r.conn, r.address, nil
	}
	return nil, "", errors.Join(ErrUnreachable, failed)
}

// dialer sends requests to the device with one certificate, wherever it is now.
// It does not offer CloseIdleConnections, because one user of a link must not
// end it for the others.
type dialer struct {
	http *http.Transport
	send func(*http.Request) (*http.Response, error)
	dial func(context.Context) (net.Conn, error)
	// removed runs when the other device turned this one away.
	removed func()
}

func (d *dialer) RoundTrip(r *http.Request) (*http.Response, error) {
	resp, err := d.send(r)
	if err != nil && !errors.Is(err, ErrUnreachable) && !errors.Is(err, ErrReplaced) && d.refused(r.Context()) {
		err = ErrRemoved
		d.removed()
	}
	return resp, err
}

// refused tells whether the other side turns this device's certificate away.
// TLS 1.3 says so only after the handshake, and a request already on its way
// can lose that answer. So this connects again and only listens.
func (d *dialer) refused(ctx context.Context) bool {
	conn, err := d.dial(ctx)
	if err != nil {
		return false
	}
	defer func() { _ = conn.Close() }()
	_ = conn.SetReadDeadline(time.Now().Add(2 * time.Second))
	_, err = conn.Read(make([]byte, 1))
	return err != nil && strings.Contains(err.Error(), "remote error: tls: bad certificate")
}

// dialer reaches a certificate at any of its addresses. found receives the
// address that worked.
func (n *Node) dialer(id string, addresses func() []string, found func(string)) (*dialer, error) {
	t, err := cloudsync.Pinned(id)
	if err != nil {
		return nil, err
	}
	config := t.TLSClientConfig
	config.ServerName = serverName
	config.Certificates = n.identity.Certificates
	config.NextProtos = []string{"h2"}
	d := &dialer{http: t, removed: func() { n.refusedBy(id) }, dial: func(ctx context.Context) (net.Conn, error) {
		conn, address, err := n.race(ctx, addresses(), config)
		if err == nil {
			found(address)
		}
		return conn, err
	}}
	d.send = func(r *http.Request) (*http.Response, error) { return n.send(id, t, r) }
	t.ForceAttemptHTTP2 = true
	t.MaxIdleConnsPerHost = 1
	// Notices a dead path without waiting for the next request to time out.
	t.HTTP2 = &http.HTTP2Config{SendPingTimeout: 15 * time.Second, PingTimeout: 10 * time.Second}
	t.DialTLSContext = func(ctx context.Context, _, _ string) (net.Conn, error) { return d.dial(ctx) }
	return d, nil
}

// refusedBy notes that a peer no longer accepts this device.
func (n *Node) refusedBy(id string) {
	n.mu.Lock()
	p := n.peers[id]
	news := p != nil && !p.Refused
	if news {
		p.Refused = true
		delete(n.online, id)
		_ = n.saveLocked()
	}
	n.mu.Unlock()
	if news {
		n.changed()
	}
}

// Transport sends requests to a paired device. Any host in a URL reaches it.
func (n *Node) Transport(id string) (http.RoundTripper, error) {
	n.mu.Lock()
	defer n.mu.Unlock()
	if n.peers[id] == nil {
		return nil, ErrUnknown
	}
	if d := n.dialers[id]; d != nil {
		return d, nil
	}
	d, err := n.dialer(id, func() []string {
		n.mu.Lock()
		defer n.mu.Unlock()
		if p := n.peers[id]; p != nil {
			return slices.Clone(p.Addresses)
		}
		return nil
	}, func(address string) {
		n.mu.Lock()
		defer n.mu.Unlock()
		if p := n.peers[id]; p != nil {
			p.Addresses = usable(append([]string{address}, p.Addresses...))
		}
	})
	if err != nil {
		return nil, err
	}
	n.dialers[id] = d
	return d, nil
}

// Hello asks a peer how to reach it from now on.
func (n *Node) Hello(ctx context.Context, id string) error {
	t, err := n.Transport(id)
	if err != nil {
		return err
	}
	ctx, cancel := context.WithTimeout(ctx, helloLimit)
	defer cancel()
	var in welcome
	status, err := call(ctx, t, http.MethodGet, "/link/v1/hello", nil, &in)
	if err == nil && status == http.StatusForbidden {
		n.refusedBy(id)
		err = ErrRemoved
	}
	n.mu.Lock()
	p := n.peers[id]
	if p == nil {
		n.mu.Unlock()
		return ErrUnknown
	}
	news := false
	switch {
	case errors.Is(err, ErrRemoved), errors.Is(err, ErrReplaced): // Already noted.
	case err == nil && status == http.StatusOK:
		news = n.seenLocked(p)
		news = news || p.Offers != in.Grants
		p.Offers = in.Grants
		if name := label(in.Name); name != "" {
			p.Name = name
		}
		// The address in use stays first, then what the peer has now.
		p.Addresses = usable(append(p.Addresses[:min(1, len(p.Addresses))], in.Addresses...))
	default:
		_, news = n.online[id]
		delete(n.online, id)
		err = errors.Join(ErrUnreachable, err)
	}
	if news {
		_ = n.saveLocked()
	}
	n.mu.Unlock()
	if news {
		n.changed()
	}
	return err
}

// Call asks a paired device and reads a 200 answer into out.
func (n *Node) Call(ctx context.Context, id, method, path string, in, out any) (int, error) {
	t, err := n.Transport(id)
	if err != nil {
		return 0, err
	}
	return call(ctx, t, method, path, in, out)
}

func call(ctx context.Context, t http.RoundTripper, method, path string, body, into any) (int, error) {
	var content io.Reader
	if body != nil {
		raw, err := json.Marshal(body)
		if err != nil {
			return 0, err
		}
		content = bytes.NewReader(raw)
	}
	r, err := http.NewRequestWithContext(ctx, method, origin+path, content)
	if err != nil {
		return 0, err
	}
	resp, err := t.RoundTrip(r)
	if err != nil {
		return 0, err
	}
	defer func() { _ = resp.Body.Close() }()
	if into != nil && resp.StatusCode == http.StatusOK {
		err = json.NewDecoder(io.LimitReader(resp.Body, maxAnswer)).Decode(into)
	}
	return resp.StatusCode, err
}

// Wake makes Run try every device now, because something suggests that one may
// be in reach again.
func (n *Node) Wake() { n.woken.Store(true) }

// Run keeps in contact with the devices this one can dial and notices when a
// device stops calling. A device that does not answer is tried less often, up
// to once a minute, until Wake, another network or the end of sleep.
func (n *Node) Run(ctx context.Context) {
	next, wait := map[string]time.Time{}, map[string]time.Duration{}
	networks, looked, last := n.networks(), time.Now(), time.Now()
	for {
		now := time.Now()
		// The monotonic clock may stand still during sleep. Round drops it.
		if now.Round(0).Sub(last.Round(0)) > napping {
			n.Wake()
		}
		last = now
		if now.Sub(looked) >= lookEvery {
			looked = now
			if here := n.networks(); !slices.Equal(here, networks) {
				networks = here
				n.Wake()
			}
		}
		if n.woken.Swap(false) {
			clear(next)
			clear(wait)
		}
		var due []string
		quiet := false
		n.mu.Lock()
		for id, p := range n.peers {
			if len(p.Addresses) > 0 && !p.Refused && !n.replaced[id] && !now.Before(next[id]) {
				due = append(due, id)
			}
		}
		for id, seen := range n.online {
			if now.Sub(seen) > seenFor {
				delete(n.online, id)
				quiet = true
			}
		}
		n.mu.Unlock()
		if quiet {
			n.changed()
		}
		results := make([]error, len(due))
		var calls sync.WaitGroup
		for i, id := range due {
			calls.Go(func() {
				if results[i] = n.Hello(ctx, id); results[i] == nil {
					_ = n.meet(ctx, id)
				}
			})
		}
		calls.Wait()
		if n.moved.Swap(false) {
			n.Meet(ctx)
		}
		for i, id := range due {
			if results[i] == nil {
				wait[id] = probeOnline
			} else {
				wait[id] = min(max(2*wait[id], probeOnline), probeSlowest)
			}
			next[id] = time.Now().Add(wait[id])
		}
		select {
		case <-ctx.Done():
			return
		case <-time.After(time.Second):
		}
	}
}

// Join uses an invitation. It returns once the link is understood; Status
// follows the rest, because the other owner has to accept.
func (n *Node) Join(ctx context.Context, link string) error {
	invite, err := parseInvitation(link)
	if err != nil {
		return err
	}
	if invite.digest == n.id {
		return errors.New("这是本机生成的配对码，请在另一台设备上使用")
	}
	n.mu.Lock()
	replaced := n.replaced[invite.digest]
	n.mu.Unlock()
	if replaced {
		n.Claim() // Pairing here again is a choice for this copy.
	}
	ctx, cancel := context.WithTimeout(ctx, inviteLife)
	j := &joining{Joining{ID: invite.digest, State: "connecting"}, cancel}
	n.mu.Lock()
	if n.join != nil {
		n.join.cancel()
	}
	n.join = j
	n.mu.Unlock()
	n.changed()
	go func() {
		defer cancel()
		state, err := n.enter(ctx, invite, j)
		n.mu.Lock()
		if n.join != j {
			n.mu.Unlock()
			return
		}
		j.State = state
		if err != nil {
			j.Error = err.Error()
		}
		n.mu.Unlock()
		n.changed()
	}()
	return nil
}

// CancelJoin stops waiting for the other device and clears its last outcome.
func (n *Node) CancelJoin() {
	n.mu.Lock()
	j := n.join
	n.join = nil
	n.mu.Unlock()
	if j != nil {
		j.cancel()
	}
}

func (n *Node) enter(ctx context.Context, invite invitation, j *joining) (string, error) {
	reached := ""
	t, err := n.dialer(invite.digest, func() []string { return invite.addresses }, func(address string) {
		n.mu.Lock()
		defer n.mu.Unlock()
		reached = address
	})
	if err != nil {
		return "failed", ErrInvitation
	}
	defer t.http.CloseIdleConnections()
	self := n.Self()
	n.mu.Lock()
	listening, port := n.server != nil, n.port
	n.mu.Unlock()
	in := enrolment{Code: invite.code, Name: self.Name, Platform: self.Platform}
	if listening || n.desktop {
		in.Addresses = candidates(port)
	}
	status, err := call(ctx, t, http.MethodPost, "/link/v1/enrol", in, nil)
	switch {
	case errors.Is(err, ErrRemoved) || err == nil && status == http.StatusForbidden:
		return "failed", ErrInvitation
	case err != nil:
		return "failed", ErrUnreachable
	case status != http.StatusAccepted:
		return "failed", ErrInvitation
	}
	n.mu.Lock()
	j.State = "waiting"
	n.mu.Unlock()
	n.changed()
	for {
		var out welcome
		status, err = call(ctx, t, http.MethodGet, "/link/v1/enrol", nil, &out)
		if ctx.Err() != nil {
			return "failed", errors.New("对方没有在五分钟内确认，请重新配对")
		}
		switch {
		case errors.Is(err, ErrRemoved) || err == nil && status == http.StatusForbidden:
			return "declined", nil
		case err != nil: // A lost connection does not lose the answer.
			select {
			case <-ctx.Done():
			case <-time.After(time.Second):
			}
			continue
		case status != http.StatusOK:
			continue
		}
		now := time.Now().UnixMilli()
		n.mu.Lock()
		grants := Grants{Presence: true}
		if p := n.peers[invite.digest]; p != nil {
			grants = p.Grants // Pairing again changes nothing the learner chose here.
		} else if len(n.peers) >= maxPeers {
			n.mu.Unlock()
			return "failed", errTooMany
		}
		n.peers[invite.digest] = &peer{
			Device: Device{ID: invite.digest, Name: label(out.Name), Platform: label(out.Platform)}, Grants: grants, Offers: out.Grants,
			Addresses: usable(append(append([]string{reached}, out.Addresses...), invite.addresses...)), PairedAt: now, LastSeen: now,
		}
		n.online[invite.digest] = time.Now()
		j.Name = label(out.Name)
		err = n.saveLocked()
		n.mu.Unlock()
		if err != nil {
			return "failed", err
		}
		// The other device can only dial back if this one listens.
		if n.desktop {
			_ = n.Listen()
		}
		return "accepted", nil
	}
}
