package devicelink

import (
	"context"
	"crypto/tls"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/relay"
)

const relayKey = "a key for tests only"

// startRelay returns a relay, or the one that COURSIVE_RELAY_URL names.
func startRelay(t *testing.T) string {
	t.Helper()
	if url := os.Getenv("COURSIVE_RELAY_URL"); url != "" {
		return url
	}
	server := httptest.NewServer(&relay.Server{Key: relayKey})
	t.Cleanup(server.Close)
	return server.URL
}

func sealing(n *Node) *Node {
	n.Seal = func(s string) (string, error) { return "sealed:" + s, nil }
	n.Unseal = func(s string) (string, error) { return strings.TrimPrefix(s, "sealed:"), nil }
	return n
}

// away returns an invitation as another network sees it: no address works.
func away(t *testing.T, n *Node) string {
	t.Helper()
	i, err := n.Invite()
	if err != nil {
		t.Fatal(err)
	}
	u, err := url.Parse(i.Link)
	if err != nil {
		t.Fatal(err)
	}
	q := u.Query()
	q["a"] = []string{"192.0.2.1:7742"}
	u.RawQuery = q.Encode()
	return u.String()
}

// hide keeps the peer from telling its real addresses, which would work here.
func (n *Node) hide(id string) {
	n.mu.Lock()
	defer n.mu.Unlock()
	n.peers[id].Addresses = []string{"192.0.2.1:7742"}
}

func overRelay(t *testing.T) (desk, phone *Node) {
	t.Helper()
	desk, phone = sealing(device(t, "Desk")), device(t, "Phone")
	phone.desktop = false
	if err := desk.UseRelay(t.Context(), startRelay(t)+"/", relayKey); err != nil {
		t.Fatal(err)
	}
	if err := phone.Join(t.Context(), away(t, desk)); err != nil {
		t.Fatal(err)
	}
	until(t, "a request", func() bool { return len(desk.Devices().Requests) == 1 })
	if err := desk.Answer(phone.id, true, Grants{Presence: true}); err != nil {
		t.Fatal(err)
	}
	until(t, "the answer", func() bool { return outcome(phone) == "accepted" })
	phone.hide(desk.id)
	return desk, phone
}

func TestDevicesPairAndMeetThroughARelay(t *testing.T) {
	desk, phone := overRelay(t)
	if err := phone.Hello(t.Context(), desk.id); err != nil {
		t.Fatal(err)
	}
	for _, n := range []*Node{desk, phone} {
		if p := n.Devices().Paired[0]; !p.Relayed || p.State != "online" {
			t.Fatalf("%+v", p)
		}
	}
	if d := phone.Devices(); d.Relay != nil || d.Paired[0].Relay == "" {
		t.Fatalf("the phone knows of its peer's relay only: %+v", d)
	}
	// A device that is removed is turned away here as well.
	if err := desk.Remove(phone.id); err != nil {
		t.Fatal(err)
	}
	if err := phone.Hello(t.Context(), desk.id); err != ErrRemoved {
		t.Fatalf("a removed device: %v", err)
	}
}

// A request that is under way when a direct path appears ends on the relay.
// The next one takes the direct path.
func TestALinkLeavesTheRelayWithoutLosingARequest(t *testing.T) {
	desk, phone := overRelay(t)
	phone.dropLink(desk.id)
	started, finish := make(chan struct{}), make(chan struct{})
	desk.stop()
	desk.Handle("GET /link/v1/slow", func(Grants) bool { return true }, func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusOK)
		_ = http.NewResponseController(w).Flush()
		close(started)
		<-finish
		_, _ = io.WriteString(w, "whole")
	})
	if err := desk.Listen(); err != nil {
		t.Fatal(err)
	}
	until(t, "the relay again", func() bool { return desk.Devices().Relay != nil && desk.Devices().Relay.State == "ready" })
	link, err := phone.Transport(desk.id)
	if err != nil {
		t.Fatal(err)
	}
	r, _ := http.NewRequestWithContext(t.Context(), http.MethodGet, origin+"/link/v1/slow", nil)
	slow, err := link.RoundTrip(r)
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = slow.Body.Close() }()
	<-started
	if !phone.Devices().Paired[0].Relayed {
		t.Fatal("the request did not take the relay")
	}
	old := phone.dialers[desk.id].relayed.Load()

	phone.goDirect(t.Context(), desk.id)
	if !phone.Devices().Paired[0].Relayed {
		t.Fatal("left the relay without a direct path")
	}
	phone.mu.Lock()
	phone.peers[desk.id].Addresses = []string{desk.loopback(t)}
	phone.mu.Unlock()
	phone.goDirect(t.Context(), desk.id)
	if err = phone.Hello(t.Context(), desk.id); err != nil || phone.Devices().Paired[0].Relayed || desk.Devices().Paired[0].Relayed {
		t.Fatalf("the next request: %v %+v", err, phone.Devices().Paired[0])
	}
	close(finish)
	if body, err := io.ReadAll(slow.Body); err != nil || string(body) != "whole" {
		t.Fatalf("the request under way: %q %v", body, err)
	}
	ended := old.NetConn().(interface{ Done() <-chan struct{} }).Done()
	select {
	case <-ended:
	case <-time.After(5 * time.Second):
		t.Fatal("the relayed connection stays open without a use")
	}
}

func (n *Node) dropLink(id string) {
	n.mu.Lock()
	d := n.dialers[id]
	delete(n.dialers, id)
	n.mu.Unlock()
	if d != nil {
		d.http.Load().CloseIdleConnections()
	}
}

// Whoever has the shared token gets in without pairing. That is for one's own
// network only.
func TestTheSharedTokenDoesNotWorkThroughARelay(t *testing.T) {
	desk, phone := overRelay(t)
	if err := desk.Serve(nil, http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { t.Error("served a token client") })); err != nil {
		t.Fatal(err)
	}
	raw, err := relay.Dial(t.Context(), *phone.peers[desk.id].Relay)
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = raw.Close() }()
	conn := tls.Client(raw, &tls.Config{InsecureSkipVerify: true, ServerName: "desk"})
	if err = conn.HandshakeContext(t.Context()); err == nil {
		t.Fatal("a token client reached the computer through the relay")
	}
}

func TestARelayIsSavedOnlyWhenItWorks(t *testing.T) {
	data, url := t.TempDir(), startRelay(t)
	page := httptest.NewServer(http.NotFoundHandler())
	defer page.Close()
	desk, err := Open(data, "0")
	if err != nil {
		t.Fatal(err)
	}
	sealing(desk).desktop = true
	for name, c := range map[string][3]string{
		"wrong key":       {url, "another key", RelayRefused.Error()},
		"no key":          {url, "", RelayNeedsKey.Error()},
		"another website": {page.URL, relayKey, RelayUnknown.Error()},
		"plain HTTP":      {"http://relay.example.com", relayKey, RelayAddress.Error()},
	} {
		if err = desk.UseRelay(t.Context(), c[0], c[1]); err == nil || err.Error() != c[2] || desk.Devices().Relay != nil {
			t.Errorf("%s: %v %+v", name, err, desk.Devices().Relay)
		}
	}
	if err = desk.UseRelay(t.Context(), url, relayKey); err != nil {
		t.Fatal(err)
	}
	room := desk.relay.Route()
	// A mistake later leaves the working one alone.
	if err = desk.UseRelay(t.Context(), url, "another key"); err == nil {
		t.Fatal("accepted a wrong key")
	}
	until(t, "the earlier relay", func() bool { r := desk.Devices().Relay; return r != nil && r.State == "ready" })
	raw, _ := os.ReadFile(filepath.Join(data, relayFile))
	if !strings.Contains(string(raw), `"sealed:`+relayKey) {
		t.Fatalf("the key is not sealed: %s", raw)
	}
	desk.Close()

	if desk, err = Open(data, "0"); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(desk.Close)
	sealing(desk).desktop = true
	if err = desk.Resume(); err != nil {
		t.Fatal(err)
	}
	until(t, "the relay after a restart", func() bool { r := desk.Devices().Relay; return r != nil && r.State == "ready" })
	if desk.relay.Route() != room {
		t.Fatal("a restart changed the room that paired devices know")
	}
	if err = desk.ForgetRelay(); err != nil || desk.Devices().Relay != nil {
		t.Fatalf("%v %+v", err, desk.Devices().Relay)
	}
	if _, err = os.Stat(filepath.Join(data, relayFile)); !os.IsNotExist(err) {
		t.Fatal("the key is still there")
	}
	ctx, cancel := context.WithTimeout(t.Context(), 5*time.Second)
	defer cancel()
	until(t, "the empty room", func() bool { _, err := relay.Dial(ctx, room); return err != nil })
}
