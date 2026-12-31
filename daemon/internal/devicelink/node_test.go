package devicelink

import (
	"context"
	"crypto/tls"
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/http"
	"os"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/cloudsync"
)

func device(t *testing.T, name string) *Node {
	t.Helper()
	n, err := Open(t.TempDir(), "0")
	if err != nil {
		t.Fatal(err)
	}
	n.desktop = true
	n.Name = func() string { return name }
	t.Cleanup(n.Close)
	return n
}

func (n *Node) loopback(t *testing.T) string {
	t.Helper()
	if err := n.Listen(); err != nil {
		t.Fatal(err)
	}
	return net.JoinHostPort("127.0.0.1", n.port)
}

func invite(t *testing.T, host *Node) string {
	t.Helper()
	i, err := host.Invite(host.loopback(t))
	if err != nil {
		t.Fatal(err)
	}
	return i.Link
}

func until(t *testing.T, what string, ok func() bool) {
	t.Helper()
	for end := time.Now().Add(10 * time.Second); time.Now().Before(end); time.Sleep(5 * time.Millisecond) {
		if ok() {
			return
		}
	}
	t.Fatalf("timed out: %s", what)
}

func outcome(n *Node) string {
	if j := n.Devices().Joining; j != nil {
		return j.State
	}
	return ""
}

func pair(t *testing.T, host, guest *Node, grants Grants) {
	t.Helper()
	if err := guest.Join(t.Context(), invite(t, host)); err != nil {
		t.Fatal(err)
	}
	until(t, "a request", func() bool { return len(host.Devices().Requests) == 1 })
	if len(host.Devices().Paired) != 0 && host.Devices().Paired[0].ID == guest.id {
		t.Fatal("a device was paired before its owner accepted it")
	}
	if err := host.Answer(guest.id, true, grants); err != nil {
		t.Fatal(err)
	}
	until(t, "the answer", func() bool { return outcome(guest) == "accepted" })
}

func TestRemovingOneDeviceRefusesOnlyThatDevice(t *testing.T) {
	desk, phone, tablet := device(t, "Desk"), device(t, "Ph\u202eone\n"), device(t, "Tablet")
	pair(t, desk, phone, Grants{Presence: true})
	pair(t, desk, tablet, Grants{Presence: true, Run: true})
	paired := desk.Devices().Paired
	if len(paired) != 2 || paired[0].Name != "Phone" || paired[1].Name != "Tablet" || paired[0].Grants.Run || !paired[1].Grants.Run {
		t.Fatalf("paired: %+v", paired)
	}
	for _, n := range []*Node{phone, tablet} {
		if err := n.Hello(t.Context(), desk.id); err != nil {
			t.Fatal(err)
		}
	}
	if err := desk.Remove(phone.id); err != nil {
		t.Fatal(err)
	}
	if err := phone.Hello(t.Context(), desk.id); !errors.Is(err, ErrRemoved) || phone.Devices().Paired[0].State != "removed" {
		t.Fatalf("a removed device: %v %+v", err, phone.Devices().Paired)
	}
	if err := tablet.Hello(t.Context(), desk.id); err != nil {
		t.Fatalf("the other device was cut off too: %v", err)
	}
	// Pairing again works, and restores the link that was refused.
	pair(t, desk, phone, Grants{Presence: true})
	if err := phone.Hello(t.Context(), desk.id); err != nil || phone.Devices().Paired[0].State != "online" {
		t.Fatalf("after pairing again: %v %+v", err, phone.Devices().Paired)
	}
}

// A removed device keeps no open connection to work with.
func TestRemovingADeviceEndsItsOpenConnection(t *testing.T) {
	desk, phone := device(t, "Desk"), device(t, "Phone")
	pair(t, desk, phone, Grants{})
	if err := phone.Hello(t.Context(), desk.id); err != nil {
		t.Fatal(err)
	}
	open := func() int {
		desk.mu.Lock()
		defer desk.mu.Unlock()
		return len(desk.conns)
	}
	if open() != 1 {
		t.Fatalf("%d connections", open())
	}
	if err := desk.Remove(phone.id); err != nil {
		t.Fatal(err)
	}
	until(t, "the connection to end", func() bool { return open() == 0 })
}

func TestInvitationsWorkOnceAndExpire(t *testing.T) {
	desk, phone, other := device(t, "Desk"), device(t, "Phone"), device(t, "Other")
	link := invite(t, desk)
	if err := phone.Join(t.Context(), link); err != nil {
		t.Fatal(err)
	}
	until(t, "a request", func() bool { return len(desk.Devices().Requests) == 1 })
	try := func(link string) {
		t.Helper()
		if err := other.Join(t.Context(), link); err != nil {
			return
		}
		until(t, "a refusal", func() bool { return outcome(other) == "failed" })
	}
	try(link) // Used.
	try(strings.Replace(invite(t, desk), "c=", "c=X", 1))
	expired := invite(t, desk)
	desk.mu.Lock()
	for code := range desk.invites {
		desk.invites[code] = time.Now().Add(-time.Second)
	}
	desk.mu.Unlock()
	try(expired)
	// A code for this computer is worthless at another one.
	i, _ := parseInvitation(invite(t, desk))
	i.digest = other.id
	third := device(t, "Third")
	if err := third.Join(t.Context(), i.String()); err != nil {
		t.Fatal(err)
	}
	until(t, "a refusal", func() bool { return outcome(third) == "failed" })
	if got := desk.Devices(); len(got.Paired) != 0 || len(got.Requests) != 1 || got.Requests[0].ID != phone.id {
		t.Fatalf("devices: %+v", got)
	}
	if err := desk.Answer(phone.id, false, Grants{}); err != nil {
		t.Fatal(err)
	}
	until(t, "the answer", func() bool { return outcome(phone) == "declined" })
	if len(phone.Devices().Paired)+len(desk.Devices().Paired) != 0 {
		t.Fatal("a declined device was paired")
	}
	if err := desk.Join(t.Context(), invite(t, desk)); err == nil {
		t.Fatal("a device paired with itself")
	}
	for _, bad := range []string{"", "https://example.com", "coursive://pair?v=1", "coursive://pair?v=2&" + strings.SplitN(link, "&", 2)[1]} {
		if phone.Join(t.Context(), bad) == nil {
			t.Fatalf("accepted %q", bad)
		}
	}
}

// Clients that share a token use the same port and must not reach a link.
func TestATokenClientCannotReachALink(t *testing.T) {
	desk, phone, stranger := device(t, "Desk"), device(t, "Phone"), device(t, "Stranger")
	pair(t, desk, phone, Grants{})
	address := desk.loopback(t)
	shared, err := cloudsync.Pinned(desk.id)
	if err != nil {
		t.Fatal(err)
	}
	defer shared.CloseIdleConnections()
	get := func(path string) (string, error) {
		r, _ := http.NewRequest(http.MethodGet, "https://"+address+path, nil)
		r.Header.Set("Authorization", "Bearer shared")
		resp, err := shared.RoundTrip(r)
		if err != nil {
			return "", err
		}
		defer resp.Body.Close()
		body, _ := io.ReadAll(resp.Body)
		return string(body), nil
	}
	if _, err := get("/v1/"); err == nil {
		t.Fatal("answered a token client without hosting one")
	}
	if err = desk.Serve(nil, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { _, _ = io.WriteString(w, "legacy "+r.URL.Path) })); err != nil {
		t.Fatal(err)
	}
	if body, err := get("/link/v1/hello"); err != nil || body != "legacy /link/v1/hello" {
		t.Fatalf("%q %v", body, err)
	}
	// No certificate, then one that nobody accepted.
	for _, certificates := range [][]tls.Certificate{nil, stranger.identity.Certificates} {
		conn, err := tls.Dial("tcp", address, &tls.Config{InsecureSkipVerify: true, ServerName: serverName, NextProtos: []string{"h2"}, Certificates: certificates})
		if err != nil {
			continue
		}
		_ = conn.SetDeadline(time.Now().Add(5 * time.Second))
		if _, err = io.ReadAll(conn); err == nil || !strings.Contains(err.Error(), "remote error") {
			t.Fatalf("not refused: %v", err)
		}
		_ = conn.Close()
	}
	// Hosting ends without ending the link.
	if err = desk.Serve(nil, nil); err != nil {
		t.Fatal(err)
	}
	if err = phone.Hello(t.Context(), desk.id); err != nil {
		t.Fatal(err)
	}
}

// The first address leads nowhere and the second to another computer. Only
// the certificate tells which one is right.
func TestADeviceIsFoundAtItsNewAddress(t *testing.T) {
	data := t.TempDir()
	desk, err := Open(data, "0")
	if err != nil {
		t.Fatal(err)
	}
	desk.desktop = true
	phone, impostor := device(t, "Phone"), device(t, "Desk")
	pair(t, desk, phone, Grants{Presence: true})
	id := desk.id
	desk.Close()
	if err = phone.Hello(t.Context(), id); err == nil || phone.Devices().Paired[0].State != "offline" {
		t.Fatalf("a closed device answered: %v", err)
	}
	// The same computer after a restart, elsewhere.
	if desk, err = Open(data, "0"); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(desk.Close)
	desk.desktop = true
	if err = desk.Resume(); err != nil || desk.id != id || len(desk.Devices().Paired) != 1 {
		t.Fatalf("after a restart: %v %+v", err, desk.Devices())
	}
	phone.mu.Lock()
	phone.peers[id].Addresses = []string{"192.0.2.1:7742", impostor.loopback(t), desk.loopback(t)}
	phone.mu.Unlock()
	start := time.Now()
	if err = phone.Hello(t.Context(), id); err != nil {
		t.Fatal(err)
	}
	if took := time.Since(start); took > 3*time.Second {
		t.Fatalf("an unreachable address delayed the link by %v", took)
	}
	if first := phone.Devices().Paired[0].Addresses[0]; first != desk.loopback(t) {
		t.Fatalf("remembered %s", first)
	}
}

// Backups and copied libraries read the library, never this private file.
func TestPairedDevicesStayPrivate(t *testing.T) {
	desk, phone := device(t, "Desk"), device(t, "Phone")
	pair(t, desk, phone, Grants{Sync: true})
	raw, err := desk.data.ReadFile(peersFile)
	if err != nil {
		t.Fatal(err)
	}
	var s stored
	if json.Unmarshal(raw, &s) != nil || len(s.Peers) != 1 || !s.Peers[0].Grants.Sync {
		t.Fatalf("%s", raw)
	}
	if info, _ := desk.data.Stat(peersFile); info.Mode().Perm() != 0o600 && os.PathSeparator == '/' {
		t.Fatalf("mode %v", info.Mode())
	}
	if err = desk.Allow(phone.id, Grants{}); err != nil || desk.Devices().Paired[0].Grants.Sync {
		t.Fatal("a grant was not withdrawn", err)
	}
}

func TestRunNoticesADeviceThatStopsCalling(t *testing.T) {
	desk, phone := device(t, "Desk"), device(t, "Phone")
	pair(t, desk, phone, Grants{})
	changes := make(chan struct{}, 64)
	desk.Changed = func() { changes <- struct{}{} }
	desk.mu.Lock()
	desk.peers[phone.id].Addresses = nil // A phone does not listen.
	desk.online[phone.id] = time.Now().Add(-2 * seenFor)
	desk.mu.Unlock()
	ctx, cancel := context.WithCancel(t.Context())
	defer cancel()
	go desk.Run(ctx)
	select {
	case <-changes:
	case <-time.After(5 * time.Second):
		t.Fatal("nothing said the device went offline")
	}
}

func TestRunTriesAgainWhenTheLearnerComesBack(t *testing.T) {
	desk, phone := device(t, "Desk"), device(t, "Phone")
	pair(t, desk, phone, Grants{})
	port := desk.port
	desk.stop()
	ctx, cancel := context.WithCancel(t.Context())
	defer cancel()
	go phone.Run(ctx)
	online := func() bool { return phone.Devices().Paired[0].State == "online" }
	until(t, "the computer to be missed", func() bool { return !online() })
	time.Sleep(1500 * time.Millisecond) // The next attempt is 20 seconds away.
	desk.port = port
	if err := desk.Listen(); err != nil {
		t.Fatal(err)
	}
	if time.Sleep(1500 * time.Millisecond); online() {
		t.Fatal("the attempts did not slow down")
	}
	phone.Wake()
	until(t, "the computer", online)
}

func TestRunTriesAgainOnAnotherNetwork(t *testing.T) {
	desk, phone := device(t, "Desk"), device(t, "Phone")
	pair(t, desk, phone, Grants{})
	var here atomic.Value
	here.Store("192.0.2.7")
	phone.networks = func() []string { return []string{here.Load().(string)} }
	go phone.Run(t.Context())
	offered := func() bool { return phone.Devices().Paired[0].Offers.Presence }
	until(t, "the first contact", func() bool { return phone.Devices().Paired[0].State == "online" })
	time.Sleep(200 * time.Millisecond)
	if err := desk.Allow(phone.id, Grants{Presence: true}); err != nil {
		t.Fatal(err)
	}
	if time.Sleep(1500 * time.Millisecond); offered() {
		t.Fatal("asked again without a reason")
	}
	here.Store("198.51.100.7")
	until(t, "contact from the other network", offered) // Otherwise after 20 seconds.
}

// The race detector watches this one: a computer may start to listen, which
// chooses the port, while Run is active.
func TestListenWhileRunning(t *testing.T) {
	desk := device(t, "Desk")
	done := make(chan struct{})
	ctx, cancel := context.WithCancel(t.Context())
	go func() { desk.Run(ctx); close(done) }()
	for range 20 {
		if err := desk.Listen(); err != nil {
			t.Fatal(err)
		}
		time.Sleep(time.Millisecond)
	}
	cancel()
	<-done
}

// A copied data directory has the same identity. Only one copy may work, and
// neither may keep taking the place of the other.
func TestACopyOfADeviceIsTurnedAway(t *testing.T) {
	desk := device(t, "Desk")
	dir := t.TempDir()
	open := func(dir string) *Node {
		t.Helper()
		n, err := Open(dir, "0")
		if err != nil {
			t.Fatal(err)
		}
		n.networks = func() []string { return nil }
		t.Cleanup(n.Close)
		return n
	}
	first := open(dir)
	pair(t, desk, first, Grants{Presence: true})
	if err := first.Hello(t.Context(), desk.id); err != nil {
		t.Fatal(err)
	}

	copied := t.TempDir()
	if err := os.CopyFS(copied, os.DirFS(dir)); err != nil {
		t.Fatal(err)
	}
	second := open(copied)
	if second.id != first.id {
		t.Fatal("the copy has another identity")
	}
	if err := second.Hello(t.Context(), desk.id); err != nil {
		t.Fatal(err)
	}
	state := func(n *Node) string { return n.Devices().Paired[0].State }
	if err := first.Hello(t.Context(), desk.id); !errors.Is(err, ErrReplaced) || state(first) != "replaced" {
		t.Fatalf("the earlier copy: %v %s", err, state(first))
	}

	// It asks no more, however often something wakes it.
	calls := func() int {
		desk.mu.Lock()
		defer desk.mu.Unlock()
		return len(desk.conns)
	}
	first.dialers[desk.id].http.Load().CloseIdleConnections()
	until(t, "the connection to end", func() bool { return calls() == 1 })
	ctx, stop := context.WithCancel(t.Context())
	defer stop()
	go first.Run(ctx)
	first.Wake()
	if status, err := first.Call(t.Context(), desk.id, http.MethodGet, "/link/v1/hello", nil, nil); !errors.Is(err, ErrReplaced) {
		t.Fatalf("a request of the replaced copy: %d %v", status, err)
	}
	time.Sleep(1200 * time.Millisecond)
	if state(first) != "replaced" || calls() != 1 {
		t.Fatalf("the replaced copy called again: %s %d", state(first), calls())
	}
	if err := second.Hello(t.Context(), desk.id); err != nil {
		t.Fatalf("the copy in use: %v", err)
	}

	first.Claim()
	until(t, "the claimed copy", func() bool { return state(first) == "online" })
	if err := second.Hello(t.Context(), desk.id); !errors.Is(err, ErrReplaced) {
		t.Fatalf("the other copy: %v", err)
	}
	if err := second.Join(t.Context(), invite(t, desk)); err != nil {
		t.Fatal(err)
	}
	until(t, "a request", func() bool { return len(desk.Devices().Requests) == 1 })
	if err := desk.Answer(second.id, true, Grants{Presence: true}); err != nil {
		t.Fatal(err)
	}
	until(t, "the answer", func() bool { return outcome(second) == "accepted" })
	if err := second.Hello(t.Context(), desk.id); err != nil {
		t.Fatalf("pairing the replaced copy again: %v", err)
	}
	stop()

	// A restart is not a copy, however many there are.
	first.Close()
	for range 2 * maxRuns {
		again := open(dir)
		if err := again.Hello(t.Context(), desk.id); err != nil {
			t.Fatalf("after a restart: %v", err)
		}
		again.Close()
	}
}
