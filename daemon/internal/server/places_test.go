package server

import (
	"errors"
	"net"
	"testing"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/devicelink"
)

func linkNode(t *testing.T, s *Server, data string) (*devicelink.Node, string) {
	t.Helper()
	free, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	address := free.Addr().String()
	_ = free.Close()
	_, port, _ := net.SplitHostPort(address)
	n, err := devicelink.Open(data, port)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(n.Close)
	n.Here = s.Here
	n.Changed = func() { s.Bus.Publish("devices_changed", nil) }
	s.ServeCards(n)
	s.ServeWork(n)
	return n, address
}

func pairNodes(t *testing.T, host *devicelink.Node, address string, guest *devicelink.Node, grants devicelink.Grants) {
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
	eventually(t, "the pairing", func() bool {
		_ = host.Answer(guest.ID(), true, grants)
		return guest.Devices().Joining.State == "accepted"
	})
}

func eventually(t *testing.T, what string, ok func() bool) {
	t.Helper()
	for end := time.Now().Add(10 * time.Second); !ok(); time.Sleep(5 * time.Millisecond) {
		if time.Now().After(end) {
			t.Fatalf("timed out: %s", what)
		}
	}
}

func TestContinueWhatAnotherDeviceShows(t *testing.T) {
	exchange := t.TempDir()
	desk, phone := folderIntegratedServer(t, exchange), folderIntegratedServer(t, exchange)
	for _, s := range []*Server{desk, phone} {
		seedCourse(t, s, "math", "Math")
		seedLecture(t, s, "math", "limits", "Limits")
	}
	var board struct {
		ID string `json:"id"`
	}
	homeJSON(t, desk, "POST", "/api/canvases", map[string]string{"title": "Proofs"}, &board)
	path := "/api/canvases/" + board.ID + "/document"
	save := func(revision int, text string) {
		t.Helper()
		var doc map[string]any
		homeJSON(t, desk, "GET", path, nil, &doc)
		doc["objects"] = []map[string]any{{"id": "a", "type": "text", "layer": "main", "text": text, "x": 0, "y": 0, "w": 100, "h": 50}}
		homeJSON(t, desk, "PUT", path, doc, nil)
	}
	save(0, "one")
	syncIntegrated(t, desk)
	syncIntegrated(t, phone)

	deskLink, address := linkNode(t, desk, desk.Data.Roots.Data)
	phoneLink, _ := linkNode(t, phone, phone.Data.Roots.Data)
	desk.Data.Link, phone.Data.Link = deskLink, phoneLink
	pairNodes(t, deskLink, address, phoneLink, devicelink.Grants{Presence: true})

	show := func(s *Server, view map[string]any) {
		t.Helper()
		view["foreground"] = true
		homeJSON(t, s, "PUT", "/api/ui/views/"+testView, view, nil)
	}
	elsewhere := func() []placeElsewhere {
		t.Helper()
		var out placesElsewhere
		homeJSON(t, phone, "GET", "/api/devices/places", nil, &out)
		return out.Places
	}
	if got := elsewhere(); len(got) != 0 {
		t.Fatalf("before anything was opened: %+v", got)
	}
	show(desk, map[string]any{"page": "canvas", "canvas_id": board.ID, "viewport": []float64{10, 20, 300, 200}})
	got := elsewhere()
	if len(got) != 1 || got[0].Canvas != board.ID || got[0].Title != "Proofs" || !got[0].Arrived || len(got[0].Viewport) != 4 || got[0].Viewport[1] != 20 {
		t.Fatalf("the open canvas: %+v", got)
	}

	save(1, "two")
	if got = elsewhere(); len(got) != 1 || got[0].Arrived || got[0].Title != "Proofs" {
		t.Fatalf("an edit that is not here yet: %+v", got)
	}
	syncIntegrated(t, desk)
	syncIntegrated(t, phone)
	if got = elsewhere(); len(got) != 1 || !got[0].Arrived {
		t.Fatalf("after the sync: %+v", got)
	}

	// Whoever was used last is where the learner is.
	show(phone, map[string]any{"page": "lecture", "lecture_id": "limits"})
	if got = elsewhere(); len(got) != 0 {
		t.Fatalf("an older place was offered: %+v", got)
	}
	save(2, "three")
	if got = elsewhere(); len(got) != 1 {
		t.Fatalf("an edit did not count as being there: %+v", got)
	}
	show(desk, map[string]any{"page": "lecture", "lecture_id": "limits", "player": map[string]any{"lecture_id": "limits", "position_ms": 61000, "playing": true}})
	if got = elsewhere(); len(got) != 1 || got[0].Title != "Limits" || got[0].Position != 61000 || !got[0].Arrived {
		t.Fatalf("the lecture: %+v", got)
	}
	show(desk, map[string]any{"page": "canvas", "canvas_id": "0123456789abcdef0123456789abcdef"})
	if got = elsewhere(); len(got) != 0 {
		t.Fatalf("a canvas that never comes here was offered: %+v", got)
	}
}
