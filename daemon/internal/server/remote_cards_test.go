package server

import (
	"context"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/agent"
	"github.com/walkerkiller/coursive/daemon/internal/devicelink"
)

func TestAnotherDeviceAnswersExactlyTheCardItSaw(t *testing.T) {
	f, phone := newAppFixture(t), folderIntegratedServer(t, t.TempDir())
	desk := f.server
	deskLink, address := linkNode(t, desk, t.TempDir())
	phoneLink, _ := linkNode(t, phone, phone.Data.Roots.Data)
	phoneLink.Name = func() string { return "Phone" }
	phone.Data.Link = phoneLink
	pairNodes(t, deskLink, address, phoneLink, devicelink.Grants{Presence: true})
	go phone.FollowCards(t.Context(), phoneLink)

	key := f.grant()["key"].(string)
	request := func(title string) string {
		t.Helper()
		a := f.tool(key, "create_canvas", map[string]any{"title": title, "open_in_app": false}, 200).(map[string]any)
		return a["request_id"].(string)
	}
	state := func(id string) string {
		t.Helper()
		return f.tool(key, "get_action_status", map[string]string{"request_id": id}, 200).(map[string]any)["state"].(string)
	}
	answer := func(id, digest string, accept bool) string {
		t.Helper()
		var out cardOutcome
		homeJSON(t, phone, "POST", "/api/devices/"+deskLink.ID()+"/cards/"+id, cardAnswer{digest, accept}, &out)
		return out.State
	}
	waiting := func() []pendingCard {
		t.Helper()
		var out pendingCards
		homeJSON(t, phone, "GET", "/api/devices/cards", nil, &out)
		return out.Cards
	}

	// Pairing alone shows and answers nothing.
	first := request("First")
	digest := desk.cards(t.Context()).Cards[0].Digest
	if status, err := phoneLink.Call(t.Context(), deskLink.ID(), http.MethodGet, cardsPath, nil, nil); err != nil || status != http.StatusForbidden {
		t.Fatalf("cards without the grant: %d %v", status, err)
	}
	if got := answer(first, digest, true); got != "refused" || state(first) != "pending" {
		t.Fatalf("an answer without the grant: %s", got)
	}

	if err := deskLink.Allow(phoneLink.ID(), devicelink.Grants{Approve: true}); err != nil {
		t.Fatal(err)
	}
	if err := phoneLink.Hello(t.Context(), deskLink.ID()); err != nil {
		t.Fatal(err)
	}
	eventually(t, "the first card", func() bool { return len(waiting()) == 1 })
	card := waiting()[0]
	if card.ID != first || card.Digest != digest || card.Local || card.Expires < 60_000 || !strings.Contains(string(card.Request), "First") {
		t.Fatalf("card: %+v %s", card, card.Request)
	}
	if got := answer(first, strings.Repeat("0", 64), true); got != "refused" || state(first) != "pending" {
		t.Fatalf("another operation was answered: %s", got)
	}
	if got := answer(first, digest, true); got != "accepted" || state(first) != "accepted" {
		t.Fatalf("the exact card: %s %s", got, state(first))
	}
	if got := answer(first, digest, true); got != "refused" {
		t.Fatalf("a second answer: %s", got)
	}
	rows := desk.bridge.audit.rows
	if last := rows[len(rows)-1]; last.Result != "accepted" || !strings.Contains(last.Summary, "Phone") {
		t.Fatalf("audit: %+v", last)
	}

	// The held request reports a new card at once.
	second := request("Second")
	eventually(t, "the second card", func() bool { got := waiting(); return len(got) == 1 && got[0].ID == second })
	if got := answer(second, waiting()[0].Digest, false); got != "dismissed" || state(second) != "dismissed" {
		t.Fatalf("declined: %s", got)
	}

	// Consent to an upload stays on the device that uploads.
	third := request("Third")
	desk.bridge.mu.Lock()
	desk.bridge.actions[third].Challenge = "nonce"
	desk.bridge.mu.Unlock()
	cloud := desk.cards(t.Context()).Cards[0]
	if got := answer(third, cloud.Digest, true); !cloud.Local || got != "refused" || state(third) != "pending" {
		t.Fatalf("cloud consent: %v %s", cloud.Local, got)
	}
	desk.bridge.mu.Lock()
	desk.bridge.actions[third].Deadline = time.Now().Add(-time.Second)
	desk.bridge.mu.Unlock()
	if got := answer(third, cloud.Digest, false); got != "refused" {
		t.Fatalf("an expired card: %s", got)
	}

	// Ending the grant also ends the request that is already waiting.
	fourth := request("Fourth")
	eventually(t, "the fourth card", func() bool { return len(waiting()) == 1 })
	if err := deskLink.Allow(phoneLink.ID(), devicelink.Grants{Presence: true}); err != nil {
		t.Fatal(err)
	}
	eventually(t, "no cards after the grant ended", func() bool { return len(waiting()) == 0 })
	if state(fourth) != "pending" {
		t.Fatal("ending the grant answered a card")
	}
}

// residentHost is the assistant host with one card.
type residentHost struct {
	agent.Supervisor
	answers []cardAnswer
	refusal error
}

func (h *residentHost) Call(_ context.Context, method, path string, in, out any) error {
	switch method + " " + path {
	case "GET /proposals":
		*out.(*[]conversationCard) = []conversationCard{{ID: "card", Title: "Download 3 videos", Lines: []string{"One"}, Digest: "digest"}}
		return nil
	case "POST /proposals/card/answer":
		h.answers = append(h.answers, in.(cardAnswer))
		return h.refusal
	}
	return &agent.HostError{Status: http.StatusNotFound, Message: "no card"}
}

func TestAnotherDeviceAnswersAConversationCard(t *testing.T) {
	f, host := newAppFixture(t), &residentHost{}
	f.server.Agent = host
	key := f.grant()["key"].(string)
	external := f.tool(key, "create_canvas", map[string]any{"title": "Soon gone", "open_in_app": false}, 200).(map[string]any)["request_id"].(string)
	list := f.server.cards(t.Context()).Cards
	if len(list) != 2 || list[0].ID != external || list[1].Source != "resident" || !strings.Contains(string(list[1].Request), "Download 3 videos") {
		t.Fatalf("cards: %+v", list)
	}
	in := cardAnswer{list[1].Digest, true}
	if got := f.server.answerCard(t.Context(), "card", in, "Phone"); got.State != "accepted" || len(host.answers) != 1 || host.answers[0] != in {
		t.Fatalf("answer: %+v, the host got %+v", got, host.answers)
	}
	host.refusal = &agent.HostError{Status: http.StatusConflict, Message: "answered"}
	if got := f.server.answerCard(t.Context(), "card", in, "Phone"); got != (cardOutcome{"refused", "answered"}) {
		t.Fatalf("a second answer: %+v", got)
	}
	if got := f.server.answerCard(t.Context(), "gone", in, "Phone"); got.State != "refused" {
		t.Fatalf("a card that is gone: %+v", got)
	}
	host.refusal = agent.ErrNotReady
	if got := f.server.answerCard(t.Context(), "card", in, "Phone"); got.State != "failed" {
		t.Fatalf("without the host: %+v", got)
	}
}

func TestARemoteAnswerNeverChangesTrust(t *testing.T) {
	f := newAppFixture(t)
	b := &f.server.bridge
	b.mu.Lock()
	err := b.saveTrust(deskTrustPolicy{Mode: "canvas"})
	b.mu.Unlock()
	if err != nil {
		t.Fatal(err)
	}
	key := f.grant()["key"].(string)
	canvas := f.call("POST", "/api/canvases", f.server.Token, map[string]string{"title": "Notes"}, 200).(map[string]any)["id"].(string)
	id := f.tool(key, "open_canvas", map[string]any{"canvas_id": canvas}, 200).(map[string]any)["request_id"].(string)
	list := f.server.cards(t.Context())
	if len(list.Cards) != 1 || list.Cards[0].ID != id {
		t.Fatalf("cards: %+v", list.Cards)
	}
	if got := f.server.answerCard(t.Context(), id, cardAnswer{list.Cards[0].Digest, true}, "Phone"); got.State != "accepted" {
		t.Fatalf("answer: %+v", got)
	}
	b.mu.Lock()
	defer b.mu.Unlock()
	if b.trust.Canvas != "" || b.actions[id].Trusted {
		t.Fatal("a remote answer remembered the canvas")
	}
}
