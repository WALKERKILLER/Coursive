package datasync

import (
	"context"
	"errors"
	"io"
	"net"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"testing/iotest"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/devicelink"
)

func linkNode(t *testing.T, s *Service) (*devicelink.Node, string) {
	t.Helper()
	free, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	address := free.Addr().String()
	_ = free.Close()
	_, port, _ := net.SplitHostPort(address)
	n, err := devicelink.Open(s.Roots.Data, port)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(n.Close)
	s.Link = n
	return n, address
}

func pairDevices(t *testing.T, host *devicelink.Node, address string, guest *devicelink.Node, grants devicelink.Grants) {
	t.Helper()
	invitation, err := host.Invite(address)
	if errors.Is(err, devicelink.ErrPlatform) {
		t.Skip("only a computer invites")
	}
	if err == nil {
		err = guest.Join(t.Context(), invitation.Link)
	}
	if err != nil {
		t.Fatal(err)
	}
	for end := time.Now().Add(10 * time.Second); ; time.Sleep(5 * time.Millisecond) {
		if j := guest.Devices().Joining; j.State == "accepted" {
			return
		} else if j.State == "failed" || time.Now().After(end) {
			t.Fatalf("%+v", j)
		}
		if len(host.Devices().Requests) == 1 {
			if err = host.Answer(guest.ID(), true, grants); err != nil {
				t.Fatal(err)
			}
		}
	}
}

// A client moves from the shared token to its own certificate without a
// second first sync, which would bring back what it deleted meanwhile.
func TestPairedDevicesSyncWithoutTheSharedToken(t *testing.T) {
	host, phone, tablet := newDevice(t), newDevice(t), newDevice(t)
	desk, address := linkNode(t, host.Service)
	phoneLink, _ := linkNode(t, phone.Service)
	tabletLink, _ := linkNode(t, tablet.Service)
	token := strings.Repeat("a", 40)
	if _, err := host.listen(token); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(host.StopHost)

	const kept, gone, added = "library/" + testContent + "notes/kept.md", "library/" + testContent + "notes/gone.md", "library/" + testContent + "notes/added.md"
	awaitSwitch(t, phone.Service, Settings{Kind: "cloud", URL: "https://" + address, TLSPin: desk.ID(), User: "owner", Pass: &token, Folder: "Coursive"})
	phone.write(t, kept, "kept", time.Hour)
	phone.write(t, gone, "gone", time.Hour)
	phone.sync(t)
	path, _ := phone.Roots.Abs(gone)
	if err := os.Remove(path); err != nil {
		t.Fatal(err)
	}

	pairDevices(t, desk, address, phoneLink, devicelink.Grants{Sync: true})
	st := awaitSwitch(t, phone.Service, Settings{Kind: "cloud", Peer: desk.ID()})
	if st.Peer != desk.ID() || st.HasPassword {
		t.Fatalf("status: %+v", st)
	}
	phone.write(t, added, "added", time.Minute)
	phone.sync(t)
	if phone.read(gone) != "<missing>" {
		t.Fatal("pairing brought a deleted file back")
	}

	// Pairing alone shares nothing.
	pairDevices(t, desk, address, tabletLink, devicelink.Grants{Presence: true})
	if _, err := tablet.Configure(t.Context(), Settings{Kind: "cloud", Peer: desk.ID()}); !errors.Is(err, errNotShared) {
		t.Fatalf("without the grant: %v", err)
	}
	if err := desk.Allow(tabletLink.ID(), devicelink.Grants{Sync: true}); err != nil {
		t.Fatal(err)
	}
	awaitSwitch(t, tablet.Service, Settings{Kind: "cloud", Peer: desk.ID()})
	tablet.sync(t)
	if tablet.read(kept) != "kept" || tablet.read(added) != "added" || tablet.read(gone) != "<missing>" {
		t.Fatalf("tablet: %q %q %q", tablet.read(kept), tablet.read(added), tablet.read(gone))
	}

	// The token still belongs to older clients, but not to a link.
	link, err := tabletLink.Transport(desk.ID())
	if err != nil {
		t.Fatal(err)
	}
	r, _ := http.NewRequest(http.MethodPost, "https://"+desk.ID()+"/pair", nil)
	resp, err := link.RoundTrip(r)
	if err != nil {
		t.Fatal(err)
	}
	_ = resp.Body.Close()
	if resp.StatusCode != http.StatusNotFound {
		t.Fatalf("the token route answered a link: %d", resp.StatusCode)
	}

	if err = desk.Remove(phoneLink.ID()); err != nil {
		t.Fatal(err)
	}
	if _, err = phone.Sync(t.Context()); !errors.Is(err, devicelink.ErrRemoved) {
		t.Fatalf("a removed device: %v", err)
	}
	tablet.write(t, kept, "changed", 0)
	tablet.sync(t)
	desk.Close()
	if _, err = tablet.Sync(t.Context()); !errors.Is(err, devicelink.ErrUnreachable) {
		t.Fatalf("a closed device: %v", err)
	}
	if strings.Contains(tablet.Status().Last.Error, filepath.Base(address)) {
		t.Fatal("the message names an address")
	}
}

// The other device may be away for days. What waits for it is known here.
func TestUnsentCountsWhatChangedWithoutAConnection(t *testing.T) {
	host, phone, tablet := newDevice(t), newDevice(t), newDevice(t)
	desk, address := linkNode(t, host.Service)
	if _, err := phone.Unsent(t.Context()); !errors.Is(err, ErrNotConfigured) {
		t.Fatalf("without a connection: %v", err)
	}
	token := strings.Repeat("a", 40)
	if _, err := host.listen(token); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(host.StopHost)
	settings := Settings{Kind: "cloud", URL: "https://" + address, TLSPin: desk.ID(), User: "owner", Pass: &token, Folder: "Coursive"}
	awaitSwitch(t, phone.Service, settings)

	expect := func(when string, want Unsent) {
		t.Helper()
		if got, err := phone.Unsent(t.Context()); err != nil || got != want {
			t.Fatalf("%s: %+v %v", when, got, err)
		}
	}
	const notes, slides = "library/" + testContent + "notes/", "library/" + testContent + "slides/"
	phone.write(t, notes+"one.md", "one", time.Hour)
	phone.write(t, notes+"two.md", "two", time.Hour)
	phone.write(t, slides+"a.md", "a", time.Hour)
	phone.write(t, slides+"b.md", "b", time.Hour)
	phone.sync(t)
	const received = "library/" + testContent + "tablet/c.md"
	awaitSwitch(t, tablet.Service, settings)
	tablet.write(t, received, "c", 2*time.Hour)
	tablet.sync(t)
	phone.sync(t)
	if phone.read(received) != "c" {
		t.Fatal("the other device's file did not arrive")
	}
	desk.Close()
	expect("after a sync", Unsent{Known: true})

	touched, _ := phone.Roots.Abs(slides + "a.md")
	if err := os.Chtimes(touched, time.Now(), time.Now()); err != nil {
		t.Fatal(err)
	}
	expect("the same bytes with another time", Unsent{Known: true})
	phone.write(t, notes+"one.md", "1ne", time.Minute)
	expect("an edit of the same size", Unsent{Known: true, Items: 1})
	phone.write(t, notes+"three.md", "three", time.Minute)
	expect("a second file of the same entry", Unsent{Known: true, Items: 1})
	phone.write(t, notes+"clip.mp4", "video", time.Minute)
	if err := os.Remove(touched); err != nil {
		t.Fatal(err)
	}
	expect("a removed file", Unsent{Known: true, Items: 2})
	phone.write(t, "library/"+testContent+"films/clip.mp4", "video", time.Minute)
	expect("a video that stays on this device", Unsent{Known: true, Items: 2})
	if _, err := phone.Sync(t.Context()); err == nil {
		t.Fatal("the closed device answered")
	}
	expect("after a failed round", Unsent{Known: true, Items: 2})
}

// Every client of the shared token stays named until the learner retires it.
func TestRetiringTheSharedTokenKeepsPairedDevices(t *testing.T) {
	host, phone, tablet := newDevice(t), newDevice(t), newDevice(t)
	desk, address := linkNode(t, host.Service)
	phoneLink, _ := linkNode(t, phone.Service)
	if err := host.HostReplica(t.Context()); err != nil {
		if runtime.GOOS != "linux" && runtime.GOOS != "darwin" && runtime.GOOS != "windows" {
			t.Skip("only a computer shares its library")
		}
		t.Fatal(err)
	}
	t.Cleanup(host.StopHost)
	host.sync(t)
	if got := host.SharedToken(); got.Active || len(got.Clients) != 0 {
		t.Fatalf("a token that never left: %+v", got)
	}
	if err := phone.RetireSharedToken(); !errors.Is(err, ErrNotConfigured) {
		t.Fatalf("a device that shares nothing: %v", err)
	}

	old := host.host.token
	shared := Settings{Kind: "cloud", URL: "https://" + address, TLSPin: desk.ID(), User: "owner", Pass: &old, Folder: "Coursive"}
	const kept = "library/" + testContent + "notes/kept.md"
	for _, d := range []*device{phone, tablet} {
		awaitSwitch(t, d.Service, shared)
	}
	phone.write(t, kept, "kept", time.Hour)
	phone.sync(t)
	tablet.sync(t)
	clients := host.SharedToken()
	if !clients.Active || len(clients.Clients) != 2 || clients.Clients[0].Name != DeviceName() || clients.Clients[0].LastSeen == 0 {
		t.Fatalf("two clients: %+v", clients)
	}

	pairDevices(t, desk, address, phoneLink, devicelink.Grants{Sync: true})
	awaitSwitch(t, phone.Service, Settings{Kind: "cloud", Peer: desk.ID()})
	phone.sync(t)
	if got := host.SharedToken(); !got.Active || len(got.Clients) != 1 {
		t.Fatalf("after pairing one: %+v", got)
	}

	if err := host.RetireSharedToken(); err != nil {
		t.Fatal(err)
	}
	if got := host.SharedToken(); got.Active || len(got.Clients) != 0 {
		t.Fatalf("after retiring: %+v", got)
	}
	if _, err := tablet.Sync(t.Context()); !errors.Is(err, errRetired) {
		t.Fatalf("the retired token: %v", err)
	}
	phone.write(t, kept, "edited", 0)
	phone.sync(t)
	host.sync(t)
	if host.read(kept) != "edited" {
		t.Fatalf("the host has %q", host.read(kept))
	}
	host.StopHost()
	if err := host.ResumeHost(); err != nil {
		t.Fatal(err)
	}
	host.sync(t)
	if _, err := tablet.Sync(t.Context()); err == nil {
		t.Fatal("a restart brought the retired token back")
	}
}

func TestTokenClients(t *testing.T) {
	path := filepath.Join(t.TempDir(), sharedTokenFile)
	u := &tokenUse{path: path}
	if got := u.status(); !got.Active || got.Since == 0 {
		t.Fatalf("a computer from before the record: %+v", got)
	}
	client := func(id, name, address string) tokenClient {
		return tokenClient{ID: id, TokenClient: TokenClient{Name: name, Address: address}}
	}
	if !u.seen(client("", "", "192.0.2.7")) || u.seen(client("", "", "192.0.2.7")) {
		t.Fatal("one address is one client")
	}
	if u.seen(client("aa", "Phone", "192.0.2.7")) || u.seen(client("aa", "Phone", "192.0.2.8")) || !u.seen(client("bb", "Tablet", "192.0.2.8")) {
		t.Fatal("a name follows its device")
	}
	u.seen(client("", "", "127.0.0.1"))
	if u.paired(client("cc", "Cable", "127.0.0.1")) {
		t.Fatal("a cable is shared by every device on it")
	}
	if !u.paired(client("aa", "Phone", "192.0.2.9")) {
		t.Fatal("a paired device is still listed")
	}
	again := &tokenUse{path: path}
	if got := again.status(); len(got.Clients) != 2 {
		t.Fatalf("after a restart: %+v", got)
	}
}

type roundTrip func(*http.Request) (*http.Response, error)

func (f roundTrip) RoundTrip(r *http.Request) (*http.Response, error) { return f(r) }

// A computer that closes during a request is away like any other. The
// network's own words say nothing to a learner and name the device's ID.
func TestALinkLostDuringARequestIsAnAbsentDevice(t *testing.T) {
	lost := func(r *http.Request) (*http.Response, error) {
		if r.Body != nil {
			if _, err := io.Copy(io.Discard, r.Body); err != nil {
				return nil, err
			}
		}
		return nil, io.ErrUnexpectedEOF
	}
	link := &CloudTransport{linked: true, endpoint: &url.URL{Scheme: "https", Host: "id", Path: "/v1/x/"}, client: &http.Client{Transport: roundTrip(lost)}}
	if _, err := link.request(t.Context(), "GET", "library.json", nil, ""); err != devicelink.ErrUnreachable {
		t.Fatalf("a read: %v", err)
	}
	if _, err := link.request(t.Context(), "PUT", "objects/a", strings.NewReader("a"), "*"); err != devicelink.ErrUnreachable {
		t.Fatalf("a write: %v", err)
	}
	unreadable := io.MultiReader(strings.NewReader("a"), iotest.ErrReader(os.ErrPermission))
	if _, err := link.request(t.Context(), "PUT", "objects/a", unreadable, "*"); !errors.Is(err, os.ErrPermission) {
		t.Fatalf("a local file that cannot be read: %v", err)
	}
	ctx, cancel := context.WithCancel(t.Context())
	cancel()
	if _, err := link.request(ctx, "GET", "library.json", nil, ""); errors.Is(err, devicelink.ErrUnreachable) {
		t.Fatalf("a round that was stopped: %v", err)
	}
}
