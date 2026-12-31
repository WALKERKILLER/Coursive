// Package devicelink connects this device to other devices of the same owner.
// Contract: docs/specs/0060-device-links.md
//
// Each installation has one certificate, and its digest is the device's
// identity. Two devices trust each other after one of them used an invitation
// and its owner accepted it. From then on both present their certificates. An
// address only says where to look.
package devicelink

import (
	"bytes"
	"cmp"
	"context"
	"crypto/rand"
	"crypto/sha256"
	"crypto/tls"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"runtime"
	"slices"
	"strings"
	"sync"
	"sync/atomic"
	"time"
	"unicode"

	"github.com/walkerkiller/coursive/daemon/internal/cloudsync"
	"github.com/walkerkiller/coursive/daemon/internal/relay"
	"github.com/walkerkiller/coursive/daemon/internal/vault/filecommit"
)

const (
	// Port is where a device accepts links and, until every client is paired,
	// connections that share one token.
	Port = "7742"
	// serverName is the same for every device, because TLS shows it to a relay.
	serverName = "coursive-device"

	peersFile = "devices.json"
	maxPeers  = 32
)

var (
	ErrUnknown  = errors.New("没有这台设备")
	ErrPlatform = errors.New("请在电脑上生成配对码，再用这台设备扫描")
	errTooMany  = errors.New("已配对的设备过多，请先移除不用的设备")
	ErrRemoved  = errors.New("对方已移除这台设备，请重新配对")
)

// Grants say what a peer may do on this device.
type Grants struct {
	Sync     bool `json:"sync"`
	Presence bool `json:"presence"`
	Approve  bool `json:"approve"`
	Run      bool `json:"run"`
}

// Device is how a device describes itself to a peer.
type Device struct {
	ID       string `json:"id"`
	Name     string `json:"name"`
	Platform string `json:"platform"`
}

type peer struct {
	Device
	Grants Grants `json:"grants"`
	// Offers are the grants that the other device gave this one.
	Offers    Grants   `json:"offers"`
	Addresses []string `json:"addresses,omitempty"`
	// Relay is where to meet the device when no address works.
	Relay    *relay.Route `json:"relay,omitempty"`
	PairedAt int64        `json:"paired_at"`
	LastSeen int64        `json:"last_seen"`
	// Refused is set when the other device no longer accepts this one.
	Refused bool `json:"refused,omitempty"`
}

// request is a device that used an invitation and waits for an answer.
type request struct {
	Device
	addresses []string
	relay     *relay.Route
	at        time.Time
	accepted  bool
	answered  chan struct{}
}

type joining struct {
	Joining
	cancel context.CancelFunc
}

type handler struct {
	pattern string
	allow   func(Grants) bool
	serve   http.HandlerFunc
}

// Node is this device's end of every link.
type Node struct {
	// Name labels this device on the others.
	Name func() string
	// Changed runs after pairing or reachability changed.
	Changed func()
	// Here is where the learner last was on this device, or nil.
	Here func() *Place
	// Elsewhere runs after a peer reported another lecture or canvas.
	Elsewhere func()
	// Seal and Unseal protect the relay's key on disk.
	Seal, Unseal func(string) (string, error)

	port     string
	desktop  bool
	networks func() []string // Where this device is, to notice another network.
	root     *os.Root        // the certificate
	data     *os.Root        // the peers
	identity *tls.Config
	id       string

	mu       sync.Mutex
	peers    map[string]*peer
	online   map[string]time.Time
	invites  map[string]time.Time
	requests map[string]*request
	join     *joining
	server   *http.Server
	conns    map[net.Conn]string
	legacy   http.Handler
	replica  http.Handler
	dialers  map[string]*dialer
	places   map[string]heldPlace
	handlers []handler
	run      string          // this start of this device
	runs     map[string]runs // the starts of each peer
	replaced map[string]bool // the peers that serve a copy of this device
	relayed  map[string]bool // the peers whose last contact came through a relay
	relay    *relay.Listener
	served   *relay.Listener // the one that server answers
	relaying sync.Mutex      // Held while the relay changes.
	moved    atomic.Bool
	woken    atomic.Bool
}

// Open reads the identity and the peers below the private data directory.
// The certificate keeps the name it had before links existed, so clients that
// pinned it stay connected. port is Port outside tests.
func Open(dataDir, port string) (*Node, error) {
	keys := filepath.Join(dataDir, "realtime")
	if err := os.MkdirAll(keys, 0o700); err != nil {
		return nil, err
	}
	root, err := os.OpenRoot(keys)
	if err != nil {
		return nil, err
	}
	data, err := os.OpenRoot(dataDir)
	if err != nil {
		_ = root.Close()
		return nil, err
	}
	n := &Node{
		port: port, desktop: runtime.GOOS == "darwin" || runtime.GOOS == "windows" || runtime.GOOS == "linux" && os.Getenv("COURSIVE_DEVICE") == "",
		root: root, data: data,
		peers: map[string]*peer{}, online: map[string]time.Time{}, invites: map[string]time.Time{},
		requests: map[string]*request{}, conns: map[net.Conn]string{}, dialers: map[string]*dialer{}, places: map[string]heldPlace{},
		run: newRun(), runs: map[string]runs{}, replaced: map[string]bool{}, relayed: map[string]bool{},
	}
	n.networks = func() []string { return candidates(Port) } // Only the addresses matter.
	if n.identity, n.id, err = cloudsync.Identity(root); err == nil {
		err = n.load()
	}
	if err != nil {
		_ = root.Close()
		_ = data.Close()
		return nil, err
	}
	return n, nil
}

type stored struct {
	Version int     `json:"version"`
	Peers   []*peer `json:"peers"`
}

func (n *Node) load() error {
	raw, err := n.data.ReadFile(peersFile)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return err
	}
	var s stored
	if err = json.Unmarshal(raw, &s); err != nil || s.Version != 1 {
		return errors.New("无法读取已配对的设备")
	}
	for _, p := range s.Peers {
		if p != nil && len(p.ID) == 64 {
			n.peers[p.ID] = p
		}
	}
	return nil
}

func (n *Node) saveLocked() error {
	s := stored{Version: 1, Peers: n.sortedLocked()}
	raw, err := json.Marshal(s)
	if err != nil {
		return err
	}
	return filecommit.Replace(n.data, peersFile, bytes.NewReader(raw), 0o600)
}

func (n *Node) sortedLocked() []*peer {
	out := make([]*peer, 0, len(n.peers))
	for _, p := range n.peers {
		out = append(out, p)
	}
	slices.SortFunc(out, func(a, b *peer) int { return cmp.Or(cmp.Compare(a.PairedAt, b.PairedAt), cmp.Compare(a.ID, b.ID)) })
	return out
}

func (n *Node) changed() {
	if n.Changed != nil {
		n.Changed()
	}
}

// Self describes this device.
func (n *Node) Self() Device {
	name := ""
	if n.Name != nil {
		name = n.Name()
	}
	return Device{ID: n.id, Name: label(name), Platform: runtime.GOOS}
}

// label makes a name from another device safe to show.
func label(name string) string {
	name = strings.Map(func(r rune) rune {
		if unicode.IsControl(r) || unicode.Is(unicode.Cf, r) {
			return -1
		}
		return r
	}, name)
	runes := []rune(strings.TrimSpace(name))
	return string(runes[:min(len(runes), 60)])
}

func (n *Node) expireLocked(now time.Time) {
	for code, until := range n.invites {
		if now.After(until) {
			delete(n.invites, code)
		}
	}
	for id, r := range n.requests {
		if now.Sub(r.at) > inviteLife {
			delete(n.requests, id)
			if !r.accepted {
				close(r.answered)
			}
		}
	}
}

// Invite returns a link that pairs one device within five minutes. Extra
// addresses, such as a USB tunnel, are tried like the others.
func (n *Node) Invite(extra ...string) (Invitation, error) {
	if !n.desktop {
		return Invitation{}, ErrPlatform
	}
	if err := n.Listen(); err != nil {
		return Invitation{}, err
	}
	n.mu.Lock()
	defer n.mu.Unlock()
	addresses, route := usable(append(slices.Clone(extra), candidates(n.port)...)), n.routeLocked()
	if len(addresses) == 0 && route == nil {
		return Invitation{}, errors.New("未找到可用的网络地址，请连接网络或使用 USB")
	}
	now := time.Now()
	n.expireLocked(now)
	code := rand.Text()
	until := now.Add(inviteLife)
	n.invites[code] = until
	return Invitation{Link: invitation{addresses, route, n.id, code}.String(), ExpiresAt: until.UnixMilli()}, nil
}

// Answer accepts or declines a device that used an invitation.
func (n *Node) Answer(id string, accept bool, grants Grants) error {
	n.mu.Lock()
	n.expireLocked(time.Now())
	r := n.requests[id]
	if r == nil || r.accepted {
		n.mu.Unlock()
		return ErrUnknown
	}
	if accept {
		if n.peers[id] == nil && len(n.peers) >= maxPeers {
			n.mu.Unlock()
			return errTooMany
		}
		prior := n.peers[id]
		n.peers[id] = &peer{Device: r.Device, Grants: grants, Addresses: r.addresses, Relay: r.relay, PairedAt: time.Now().UnixMilli(), LastSeen: time.Now().UnixMilli()}
		if err := n.saveLocked(); err != nil {
			if prior == nil {
				delete(n.peers, id)
			} else {
				n.peers[id] = prior
			}
			n.mu.Unlock()
			return err
		}
		r.accepted = true
	} else {
		delete(n.requests, id)
	}
	close(r.answered)
	n.mu.Unlock()
	n.changed()
	return nil
}

// Allow changes what a peer may do here.
func (n *Node) Allow(id string, grants Grants) error {
	err := n.edit(id, func(p *peer) { p.Grants = grants })
	n.Moved() // Shares or withdraws this device's place.
	return err
}

func (n *Node) edit(id string, change func(*peer)) error {
	n.mu.Lock()
	p := n.peers[id]
	if p == nil {
		n.mu.Unlock()
		return ErrUnknown
	}
	prior := *p
	change(p)
	if err := n.saveLocked(); err != nil {
		*p = prior
		n.mu.Unlock()
		return err
	}
	n.mu.Unlock()
	n.changed()
	return nil
}

// Remove forgets a peer. Its open connections end now and its certificate is
// refused from here on.
func (n *Node) Remove(id string) error {
	n.mu.Lock()
	p := n.peers[id]
	if p == nil {
		n.mu.Unlock()
		return ErrUnknown
	}
	delete(n.peers, id)
	if err := n.saveLocked(); err != nil {
		n.peers[id] = p
		n.mu.Unlock()
		return err
	}
	delete(n.online, id)
	delete(n.places, id)
	delete(n.requests, id)
	delete(n.runs, id)
	delete(n.replaced, id)
	delete(n.relayed, id)
	transport := n.dialers[id]
	delete(n.dialers, id)
	var open []net.Conn
	for c, peer := range n.conns {
		if peer == id {
			open = append(open, c)
		}
	}
	n.mu.Unlock()
	for _, c := range open {
		_ = c.Close()
	}
	if transport != nil {
		transport.http.Load().CloseIdleConnections()
	}
	n.changed()
	return nil
}

// Serve offers this device's replica to paired devices with the sync grant.
// legacy serves clients that share one token until they are paired. Nil stops
// both.
func (n *Node) Serve(replica, legacy http.Handler) error {
	n.mu.Lock()
	n.replica, n.legacy = replica, legacy
	hosting := replica != nil || legacy != nil
	idle := !hosting && len(n.peers) == 0 && len(n.invites) == 0
	n.mu.Unlock()
	if hosting {
		return n.Listen()
	}
	if idle {
		n.stop()
	}
	return nil
}

// Resume accepts links again after a start if any device is paired or this
// computer uses a relay.
func (n *Node) Resume() error {
	n.mu.Lock()
	wanted := len(n.peers) > 0
	n.mu.Unlock()
	if _, err := n.data.Stat(relayFile); err == nil {
		wanted = true
	}
	if !n.desktop || !wanted {
		return nil
	}
	return n.Listen()
}

// Handle adds a route for peers with the grant that allow checks. Call it
// before this device listens.
func (n *Node) Handle(pattern string, allow func(Grants) bool, serve http.HandlerFunc) {
	n.handlers = append(n.handlers, handler{pattern, allow, serve})
}

// Listen accepts connections, also through the relay if there is one. It does
// nothing if this device already does.
func (n *Node) Listen() error {
	fresh, err := n.listen()
	if fresh && n.Unseal != nil {
		n.resumeRelay()
	}
	return err
}

func (n *Node) listen() (bool, error) {
	n.mu.Lock()
	defer n.mu.Unlock()
	if n.server != nil {
		return false, nil
	}
	l, err := net.Listen("tcp4", net.JoinHostPort("", n.port))
	if err != nil {
		return false, err
	}
	_, n.port, _ = net.SplitHostPort(l.Addr().String())
	server := &http.Server{
		Handler:           n.routes(),
		TLSConfig:         &tls.Config{MinVersion: tls.VersionTLS13, Certificates: n.identity.Certificates, GetConfigForClient: n.greet},
		ConnContext:       func(ctx context.Context, c net.Conn) context.Context { return context.WithValue(ctx, connKey{}, c) },
		ConnState:         n.track,
		ErrorLog:          log.New(io.Discard, "", 0), // Every stranger on the network would write a line.
		ReadHeaderTimeout: 8 * time.Second, ReadTimeout: 30 * time.Minute, WriteTimeout: 30 * time.Minute, IdleTimeout: time.Minute,
	}
	n.server = server
	go func() { _ = server.ServeTLS(l, "", "") }()
	return true, nil
}

func (n *Node) stop() {
	n.mu.Lock()
	server := n.server
	n.server = nil
	n.mu.Unlock()
	n.dropRelay()
	if server != nil {
		_ = server.Close()
	}
}

// Close ends every link.
func (n *Node) Close() {
	n.CancelJoin()
	n.stop()
	n.mu.Lock()
	dialers := n.dialers
	n.dialers = map[string]*dialer{}
	_ = n.saveLocked() // Keeps when each device was last seen.
	n.mu.Unlock()
	for _, t := range dialers {
		t.http.Load().CloseIdleConnections()
	}
	_ = n.root.Close()
	_ = n.data.Close()
}

// Port is where this device accepts connections.
func (n *Node) Port() string {
	n.mu.Lock()
	defer n.mu.Unlock()
	return n.port
}

// Root holds the certificate and the replica that older clients read.
func (n *Node) Root() *os.Root { return n.root }

// PeerName is what a paired device calls itself.
func (n *Node) PeerName(id string) string {
	n.mu.Lock()
	defer n.mu.Unlock()
	if p := n.peers[id]; p != nil {
		return p.Name
	}
	return ""
}

// Allowed is what a device may do here now.
func (n *Node) Allowed(id string) Grants {
	n.mu.Lock()
	defer n.mu.Unlock()
	if p := n.peers[id]; p != nil {
		return p.Grants
	}
	return Grants{}
}

// ID is the digest of this device's certificate.
func (n *Node) ID() string { return n.id }

func digest(cs tls.ConnectionState) string {
	if len(cs.PeerCertificates) == 0 {
		return ""
	}
	sum := sha256.Sum256(cs.PeerCertificates[0].Raw)
	return hex.EncodeToString(sum[:])
}
