package devicelink

import (
	"net/http"
	"slices"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

func places(n *Node) []string {
	out := []string{}
	for _, p := range n.Places() {
		out = append(out, p.Name+":"+p.Canvas+p.Lecture)
	}
	return out
}

func TestPlacesAreTradedOnlyWithTheGrant(t *testing.T) {
	desk, phone, tablet := device(t, "Desk"), device(t, "Phone"), device(t, "Tablet")
	tip := strings.Repeat("ab", 32)
	desk.Here = func() *Place { return &Place{Canvas: "board", Tips: []string{tip}, Age: 5000} }
	phone.Here = func() *Place { return &Place{Lecture: "lesson", Position: 61000, Age: 1000} }
	pair(t, desk, phone, Grants{Presence: true})
	pair(t, desk, tablet, Grants{Sync: true})
	var news atomic.Int32
	desk.Elsewhere = func() { news.Add(1) }

	for range 2 {
		phone.Meet(t.Context())
	}
	tablet.Meet(t.Context())
	if got := places(desk); !slices.Equal(got, []string{"Phone:lesson"}) || news.Load() != 1 {
		t.Fatalf("the desk knows %v after %d changes", got, news.Load())
	}
	got := phone.Places()
	if len(got) != 1 || got[0].Canvas != "board" || !slices.Equal(got[0].Tips, []string{tip}) || got[0].Age < 5000 || got[0].Age > 60000 {
		t.Fatalf("the phone knows %+v", got)
	}
	if got := places(tablet); len(got) != 0 {
		t.Fatalf("a device without the grant learned %v", got)
	}

	// Turning it off takes back what the other device already had.
	if err := desk.Allow(phone.id, Grants{Sync: true}); err != nil {
		t.Fatal(err)
	}
	phone.Meet(t.Context())
	if got := places(phone); len(got) != 0 {
		t.Fatalf("after the grant ended: %v", got)
	}
	if err := desk.Remove(phone.id); err != nil {
		t.Fatal(err)
	}
	if got := places(desk); len(got) != 0 {
		t.Fatalf("after the removal: %v", got)
	}
}

func TestAPlaceExpiresAndIsChecked(t *testing.T) {
	desk, phone := device(t, "Desk"), device(t, "Phone")
	pair(t, desk, phone, Grants{Presence: true})
	here := &Place{Canvas: "board"}
	phone.Here = func() *Place { return here }
	phone.Meet(t.Context())
	if len(desk.Places()) != 1 {
		t.Fatal("no place")
	}
	desk.mu.Lock()
	held := desk.places[phone.id]
	held.at = held.at.Add(-placeLife - time.Second)
	desk.places[phone.id] = held
	desk.mu.Unlock()
	if len(desk.Places()) != 0 {
		t.Fatal("an old place was offered")
	}

	link, err := phone.Transport(desk.id)
	if err != nil {
		t.Fatal(err)
	}
	for name, bad := range map[string]Place{
		"nowhere":  {},
		"long ID":  {Canvas: strings.Repeat("a", 300)},
		"tip":      {Canvas: "board", Tips: []string{"../x"}},
		"camera":   {Canvas: "board", Viewport: []float64{0, 0, 0, 0}},
		"position": {Lecture: "lesson", Position: -1},
		"future":   {Lecture: "lesson", Age: -1},
		"ancient":  {Lecture: "lesson", Age: placeLife.Milliseconds() + 1},
	} {
		if status, err := call(t.Context(), link, http.MethodPost, "/link/v1/presence", exchange{&bad}, nil); err != nil || status != http.StatusOK {
			t.Fatalf("%s: %d %v", name, status, err)
		}
		if got := desk.Places(); len(got) != 0 {
			t.Fatalf("%s: kept %+v", name, got)
		}
	}
}

func TestMovingTellsTheOtherDevice(t *testing.T) {
	desk, phone := device(t, "Desk"), device(t, "Phone")
	var here atomic.Pointer[Place]
	phone.Here = here.Load
	pair(t, desk, phone, Grants{Presence: true})
	go phone.Run(t.Context())
	time.Sleep(50 * time.Millisecond) // The first contact finds no place.
	here.Store(&Place{Lecture: "lesson"})
	phone.Moved()
	until(t, "the new place", func() bool { return len(desk.Places()) == 1 })
}
