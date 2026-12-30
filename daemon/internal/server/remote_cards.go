package server

import (
	"bytes"
	"cmp"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"net/http"
	"net/url"
	"slices"
	"sync"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/agent"
	"github.com/walkerkiller/coursive/daemon/internal/devicelink"
)

// Answering the pending cards of another device of the same owner.
// Contract: docs/specs/0060-device-links.md

const (
	cardsPath = "/link/v1/cards"
	// cardsWait keeps a request open until a card appears, because a card
	// expires after five minutes and a phone cannot be called.
	cardsWait    = 25 * time.Second
	cardsLimit   = 20
	cardMaxInput = 32 << 10
)

// remoteCard is one pending request as another device sees it.
type remoteCard struct {
	ID string `json:"id"`
	// Source is external for a request of an external assistant, or resident
	// for a card that this product's assistant left in a conversation.
	Source string `json:"source"`
	// Digest names the exact operation. An answer to anything else is refused.
	Digest string `json:"digest"`
	// Request is what the same card shows on its own device: an appAction, or
	// the title and lines of a conversation card.
	Request json.RawMessage `json:"request"`
	// Local cards can only be answered where they appeared.
	Local   bool  `json:"local"`
	Expires int64 `json:"expires_ms"`
}

// conversationCard is a card of the assistant host (agent/src/bot.mjs).
type conversationCard struct {
	ID     string   `json:"id"`
	Title  string   `json:"title"`
	Lines  []string `json:"lines"`
	Digest string   `json:"digest"`
	Local  bool     `json:"local"`
}

// cardEvents are the events after which the list or the grant may differ.
var cardEvents = [][]byte{[]byte(`{"type":"desk_action"`), []byte(`{"type":"assistant_card"`), []byte(`{"type":"devices_changed"`)}

type cardList struct {
	Version string       `json:"version"`
	Cards   []remoteCard `json:"cards"`
}

type cardAnswer struct {
	Digest string `json:"digest"`
	Accept bool   `json:"accept"`
}

// cardOutcome is accepted, dismissed, refused when the card changed, was
// answered or expired, or failed. Without a reply it is unknown.
type cardOutcome struct {
	State  string `json:"state"`
	Reason string `json:"reason"`
}

func (a *appAction) digest() string {
	raw, _ := json.Marshal([]any{a.ID, a.Name, a.Caller, a.Target, a.Input, a.Phase, a.Challenge, a.Upload, a.Prepare})
	sum := sha256.Sum256(raw)
	return hex.EncodeToString(sum[:])
}

// ServeCards lets devices with the approve grant answer cards of this one.
func (s *Server) ServeCards(n *devicelink.Node) {
	allow := func(g devicelink.Grants) bool { return g.Approve }
	n.Handle("GET "+cardsPath, allow, func(w http.ResponseWriter, r *http.Request) { s.awaitCards(n, w, r) })
	n.Handle("POST "+cardsPath+"/{id}", allow, func(w http.ResponseWriter, r *http.Request) {
		var in cardAnswer
		if json.NewDecoder(http.MaxBytesReader(w, r.Body, 4<<10)).Decode(&in) != nil {
			w.WriteHeader(http.StatusBadRequest)
			return
		}
		from, _, _ := devicelink.Peer(r)
		writeJSON(w, http.StatusOK, s.answerCard(r.Context(), r.PathValue("id"), in, from.Name))
	})
}

// cards lists what waits on this device. External requests come first, because
// they expire within minutes.
func (s *Server) cards(ctx context.Context) cardList {
	out := s.externalCards()
	for _, c := range s.conversationCards(ctx) {
		if len(out.Cards) < cardsLimit {
			request, _ := json.Marshal(map[string]any{"title": c.Title, "lines": c.Lines})
			local := c.Local || len(request) > cardMaxInput
			if len(request) > cardMaxInput {
				request, _ = json.Marshal(map[string]any{"title": c.Title, "lines": []string{}})
			}
			out.Cards = append(out.Cards, remoteCard{ID: c.ID, Source: "resident", Digest: c.Digest, Request: request, Local: local})
		}
	}
	version := sha256.New()
	for _, c := range out.Cards {
		version.Write([]byte(c.Digest))
	}
	out.Version = hex.EncodeToString(version.Sum(nil))
	return out
}

// conversationCards is empty while the assistant host is not running.
func (s *Server) conversationCards(ctx context.Context) []conversationCard {
	if s.Agent == nil {
		return nil
	}
	ctx, cancel := context.WithTimeout(ctx, 2*time.Second)
	defer cancel()
	var out []conversationCard
	if err := s.Agent.Call(ctx, http.MethodGet, "/proposals", nil, &out); err != nil {
		return nil
	}
	return out
}

func (s *Server) externalCards() cardList {
	b := &s.bridge
	b.mu.Lock()
	defer b.mu.Unlock()
	now := time.Now()
	b.expire(now)
	var open []*appAction
	for _, a := range b.actions {
		if a.State == "pending" && !a.Approved && a.Phase != "working" {
			open = append(open, a)
		}
	}
	slices.SortFunc(open, func(a, b *appAction) int { return cmp.Or(a.Deadline.Compare(b.Deadline), cmp.Compare(a.ID, b.ID)) })
	out := cardList{Cards: []remoteCard{}}
	for _, a := range open[:min(len(open), cardsLimit)] {
		item := *a
		// Consent to a cloud service belongs to the device that uploads.
		card := remoteCard{ID: a.ID, Source: "external", Digest: a.digest(), Local: a.Challenge != "", Expires: max(0, a.Deadline.Sub(now).Milliseconds())}
		if len(a.Input) > cardMaxInput { // Nobody should accept what they cannot read.
			item.Input, card.Local = json.RawMessage(`{}`), true
		}
		card.Request, _ = json.Marshal(item)
		out.Cards = append(out.Cards, card)
	}
	return out
}

func (s *Server) awaitCards(n *devicelink.Node, w http.ResponseWriter, r *http.Request) {
	from, _, _ := devicelink.Peer(r)
	known := r.URL.Query().Get("known")
	changes, stop := s.Bus.Subscribe()
	defer func() { stop() }()
	timer := time.NewTimer(cardsWait)
	defer timer.Stop()
	for {
		if !n.Allowed(from.ID).Approve { // The grant ended while this waited.
			w.WriteHeader(http.StatusForbidden)
			return
		}
		list := s.cards(r.Context())
		if list.Version != known {
			writeJSON(w, http.StatusOK, list)
			return
		}
		for changed := false; !changed; {
			select {
			case <-r.Context().Done():
				return
			case <-timer.C:
				writeJSON(w, http.StatusOK, list)
				return
			case event, ok := <-changes:
				if !ok { // Fell behind; the list is read again.
					changes, stop = s.Bus.Subscribe()
				}
				changed = !ok || slices.ContainsFunc(cardEvents, func(p []byte) bool { return bytes.HasPrefix(event, p) })
			}
		}
	}
}

// answerCard does what the same button on this device does, except that it
// never changes what this device trusts.
func (s *Server) answerCard(ctx context.Context, id string, in cardAnswer, device string) cardOutcome {
	b := &s.bridge
	b.mu.Lock()
	a := b.actions[id]
	if a == nil {
		b.mu.Unlock()
		return s.answerConversationCard(ctx, id, in, device)
	}
	defer b.mu.Unlock()
	b.expire(time.Now())
	switch {
	case a.State != "pending" || a.Approved || a.Phase == "working":
		return cardOutcome{"refused", "这项请求已处理或已过期"}
	case a.digest() != in.Digest:
		return cardOutcome{"refused", "这项请求已变更，请重新查看"}
	case in.Accept && (a.Challenge != "" || len(a.Input) > cardMaxInput):
		return cardOutcome{"refused", "请在发起请求的设备上确认"}
	}
	a.AnsweredOn = device
	if !in.Accept {
		s.dismissAction(a)
		return cardOutcome{State: "dismissed"}
	}
	a.OwnerReviewed = true
	// The link may break now; the operation still runs to its end once.
	if err := s.applyAppAction(context.WithoutCancel(ctx), a); err != nil {
		a.AnsweredOn = ""
		return cardOutcome{"failed", err.Error()}
	}
	return cardOutcome{State: "accepted"}
}

func (s *Server) answerConversationCard(ctx context.Context, id string, in cardAnswer, device string) cardOutcome {
	if s.Agent == nil {
		return cardOutcome{"refused", "这项请求已处理或已过期"}
	}
	state := map[bool]string{true: "accepted", false: "dismissed"}[in.Accept]
	err := s.Agent.Call(context.WithoutCancel(ctx), http.MethodPost, "/proposals/"+url.PathEscape(id)+"/answer", in, nil)
	var refused *agent.HostError
	switch {
	case err == nil:
		s.bridge.audit.record("assistant_card", "", state, "在「"+device+"」上处理")
		return cardOutcome{State: state}
	case errors.As(err, &refused) && (refused.Status == http.StatusConflict || refused.Status == http.StatusNotFound):
		return cardOutcome{"refused", refused.Message}
	case errors.As(err, &refused):
		return cardOutcome{"failed", refused.Message}
	}
	return cardOutcome{"failed", err.Error()}
}

// pendingCard is a card of another device, for this device's learner.
type pendingCard struct {
	Device string `json:"device_id"`
	Name   string `json:"device_name"`
	remoteCard
}

type pendingCards struct {
	Cards []pendingCard `json:"cards"`
}

// remoteCards holds the cards of other devices, in memory only.
type remoteCards struct {
	mu   sync.Mutex
	held map[string][]pendingCard
}

func (c *remoteCards) set(device string, cards []pendingCard) (changed bool) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.held == nil {
		c.held = map[string][]pendingCard{}
	}
	changed = len(cards) > 0 || len(c.held[device]) > 0
	if len(cards) == 0 {
		delete(c.held, device)
	} else {
		c.held[device] = cards
	}
	return changed
}

func (c *remoteCards) drop(device, card string) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if cards, ok := c.held[device]; ok {
		c.held[device] = slices.DeleteFunc(slices.Clone(cards), func(p pendingCard) bool { return p.ID == card })
	}
}

func (c *remoteCards) list() pendingCards {
	c.mu.Lock()
	defer c.mu.Unlock()
	out := pendingCards{Cards: []pendingCard{}}
	for _, cards := range c.held {
		out.Cards = append(out.Cards, cards...)
	}
	slices.SortFunc(out.Cards, func(a, b pendingCard) int { return cmp.Compare(a.Device+a.ID, b.Device+b.ID) })
	return out
}

// FollowCards keeps one request open to every device in reach that lets this
// one answer its cards.
func (s *Server) FollowCards(ctx context.Context, n *devicelink.Node) {
	var mu sync.Mutex
	following := map[string]bool{}
	for {
		for _, d := range n.Devices().Paired {
			mu.Lock()
			start := d.State == "online" && d.Offers.Approve && !following[d.ID]
			if start {
				following[d.ID] = true
			}
			mu.Unlock()
			if start {
				go func() {
					s.followCards(ctx, n, d.Device)
					select { // A device that refuses is asked again, but not at once.
					case <-ctx.Done():
					case <-time.After(5 * time.Second):
					}
					mu.Lock()
					delete(following, d.ID)
					mu.Unlock()
				}()
			}
		}
		select {
		case <-ctx.Done():
			return
		case <-time.After(time.Second):
		}
	}
}

func (s *Server) followCards(ctx context.Context, n *devicelink.Node, d devicelink.Device) {
	publish := func(cards []pendingCard) {
		if s.remote.set(d.ID, cards) {
			s.Bus.Publish("device_cards", nil)
		}
	}
	defer publish(nil)
	for version := ""; ; {
		wait, cancel := context.WithTimeout(ctx, cardsWait+10*time.Second)
		var list cardList
		status, err := n.Call(wait, d.ID, http.MethodGet, cardsPath+"?known="+version, nil, &list)
		cancel()
		if err != nil || status != http.StatusOK {
			return
		}
		if list.Version == version {
			continue
		}
		version = list.Version
		cards := make([]pendingCard, 0, len(list.Cards))
		for _, c := range list.Cards {
			cards = append(cards, pendingCard{d.ID, d.Name, c})
		}
		publish(cards)
	}
}

func (s *Server) answerRemoteCard(n *devicelink.Node, r *http.Request) (any, error) {
	var in cardAnswer
	if err := decode(r, &in); err != nil {
		return nil, err
	}
	id, card := r.PathValue("id"), r.PathValue("card")
	ctx, cancel := context.WithTimeout(r.Context(), 30*time.Second)
	defer cancel()
	var out cardOutcome
	status, err := n.Call(ctx, id, http.MethodPost, cardsPath+"/"+url.PathEscape(card), in, &out)
	switch {
	case errors.Is(err, devicelink.ErrUnreachable), errors.Is(err, devicelink.ErrRemoved), errors.Is(err, devicelink.ErrReplaced), errors.Is(err, devicelink.ErrUnknown):
		return nil, err
	case err != nil:
		out = cardOutcome{"unknown", "没有收到答复，请在那台设备上查看结果"}
	case status == http.StatusForbidden:
		out = cardOutcome{"refused", "那台设备不再允许在这里处理请求"}
	case status != http.StatusOK:
		out = cardOutcome{"failed", "那台设备无法处理这项请求"}
	}
	// A card with any other outcome may still wait for an answer.
	if out.State == "accepted" || out.State == "dismissed" || out.State == "refused" {
		s.remote.drop(id, card)
	}
	s.Bus.Publish("device_cards", nil)
	return out, nil
}
