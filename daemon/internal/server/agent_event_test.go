package server

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/walkerkiller/coursive/daemon/internal/agent"
	"github.com/walkerkiller/coursive/daemon/internal/events"
	"github.com/walkerkiller/coursive/daemon/internal/sources"
)

func TestAgentEventTypes(t *testing.T) {
	s := &Server{Bus: events.New()}
	ch, unsub := s.Bus.Subscribe()
	defer unsub()
	cases := []struct {
		body string
		bad  bool
	}{
		{`{"type":"agent_task","data":{"phase":"finished"}}`, false},
		{`{"type":"plugin_event","data":{"plugin":"socratic","kind":"notify","text":"hi"}}`, false},
		{`{"type":"bot_event","data":{"kind":"consolidated","changes":[]}}`, false},
		{`{"type":"notes_changed","data":{}}`, true},
		{`{"type":"plugin_event","data":[1]}`, true},
		{`{"type":"plugin_event","data":null}`, true},
		{`{"type":"plugin_event"}`, true},
		{`{"type":"plugin_event","data":{"text":"` + strings.Repeat("x", 70<<10) + `"}}`, true},
	}
	for _, c := range cases {
		_, err := s.agentEvent(nil, httptest.NewRequest("POST", "/api/agent/event", strings.NewReader(c.body)))
		if (err != nil) != c.bad {
			t.Errorf("%.60s: err=%v", c.body, err)
		}
		if c.bad {
			var ae apiError
			if !errors.As(err, &ae) || ae.Code != http.StatusBadRequest {
				t.Errorf("%.60s: want HTTP 400, got %v", c.body, err)
			}
		}
	}
	if got := len(ch); got != 3 {
		t.Fatalf("published %d events, want 3", got)
	}
}

func TestAgentEventPreservesNumbersInNestedPayload(t *testing.T) {
	s := &Server{Bus: events.New()}
	ch, unsub := s.Bus.Subscribe()
	defer unsub()
	const body = `{"type":"plugin_event","data":{"kind":"update","nested":[{"id":9007199254740993}],"caption":"画布"}}`
	if _, err := s.agentEvent(nil, httptest.NewRequest("POST", "/api/agent/event", strings.NewReader(body))); err != nil {
		t.Fatal(err)
	}
	select {
	case event := <-ch:
		var got struct {
			Type string
			Data struct {
				Kind, Caption string
				Nested        []struct{ ID int64 }
			}
		}
		if err := json.Unmarshal(event, &got); err != nil {
			t.Fatal(err)
		}
		if got.Type != "plugin_event" || got.Data.Kind != "update" || got.Data.Caption != "画布" ||
			len(got.Data.Nested) != 1 || got.Data.Nested[0].ID != 9007199254740993 {
			t.Fatalf("relayed payload changed: %s", event)
		}
	default:
		t.Fatal("no relayed event")
	}
}

func TestAuthenticatedEventStreamOpensWithHello(t *testing.T) {
	s := &Server{Token: "fixture", Bus: events.New(), Sources: &sources.Registry{}, Agent: &agent.Supervisor{}}
	ctx, stop := context.WithCancel(context.Background())
	stop() // End the subscription after its initial frame.
	r := httptest.NewRequestWithContext(ctx, "GET", "/api/events", nil)
	r.Header.Set("Authorization", "Bearer fixture")
	w := httptest.NewRecorder()
	s.Handler().ServeHTTP(w, r)
	if w.Code != 200 || w.Header().Get("Content-Type") != "text/event-stream" {
		t.Fatal(w.Code, w.Header())
	}
	payload, ok := strings.CutPrefix(w.Body.String(), "data: ")
	if !ok || !strings.HasSuffix(payload, "\n\n") {
		t.Fatal("incomplete SSE frame", payload)
	}
	var frame struct {
		Type string
		Data struct{ Agent, Sources map[string]any }
	}
	if err := json.Unmarshal([]byte(payload), &frame); err != nil {
		t.Fatal(err)
	}
	if frame.Type != "hello" || frame.Data.Sources["installed"] != float64(0) || frame.Data.Agent["state"] != "" {
		t.Fatal(frame)
	}
}
