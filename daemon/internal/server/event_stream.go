package server

import (
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/events"
)

func (s *Server) events(w http.ResponseWriter, r *http.Request) {
	StreamEvents(w, r, s.Bus, func() map[string]any { return map[string]any{"sources": s.sourceState(), "agent": s.Agent.Status()} })
}

// StreamEvents binds a subscriber and its heartbeat to one HTTP response.
//
// The stream opens with hello. A client that names the last event it saw in
// ?after= receives the ones it missed. When they are no longer kept it receives
// resync and reloads what it shows.
func StreamEvents(w http.ResponseWriter, r *http.Request, bus *events.Bus, snapshot func() map[string]any) {
	_, okf := w.(http.Flusher)
	if !okf {
		http.Error(w, "streaming unsupported", 500)
		return
	}
	w.Header().Set("Content-Type", "text/event-stream")
	w.Header().Set("Cache-Control", "no-cache")
	w.Header().Set("X-Accel-Buffering", "no")
	after := r.URL.Query().Get("after")
	stream := bus.Resume(after)
	defer func() { stream.Stop() }()
	controller := http.NewResponseController(w)
	// Set the deadline only during a write. Waiting for the next event
	// must not expire an otherwise healthy connection.
	send := func(frame string) bool {
		if err := controller.SetWriteDeadline(time.Now().Add(10 * time.Second)); err == nil {
			defer controller.SetWriteDeadline(time.Time{})
		} else if !errors.Is(err, http.ErrNotSupported) {
			return false
		}
		if _, err := io.WriteString(w, frame); err != nil {
			return false
		}
		return controller.Flush() == nil
	}
	greeting := map[string]any{"type": "hello", "data": snapshot()}
	if after == "" {
		// The first position this client can resume from. A resuming client
		// keeps its own until the missed events arrive.
		greeting["id"] = stream.At
	}
	hello, err := json.Marshal(greeting)
	if err != nil {
		http.Error(w, "event snapshot unavailable", http.StatusInternalServerError)
		return
	}
	if !send("data: " + string(hello) + "\n\n") {
		return
	}
	last := after
	if after == "" {
		last = stream.At
	}
	// catchUp sends what the resumed stream missed, or asks for a reload.
	catchUp := func() bool {
		if !stream.Complete {
			last = stream.At
			return send(`data: {"type":"resync","data":null,"id":"` + stream.At + "\"}\n\n")
		}
		for _, msg := range stream.Missed {
			if !send("data: " + string(msg) + "\n\n") {
				return false
			}
			last = events.ID(msg)
		}
		return true
	}
	if after != "" && !catchUp() {
		return
	}
	ping := time.NewTicker(20 * time.Second)
	defer ping.Stop()
	for {
		select {
		case <-r.Context().Done():
			return
		case msg, open := <-stream.Events:
			if !open {
				stream = bus.Resume(last)
				if !catchUp() {
					return
				}
				continue
			}
			if !send("data: " + string(msg) + "\n\n") {
				return
			}
			last = events.ID(msg)
		case <-ping.C:
			if !send(": ping\n\n") {
				return
			}
		}
	}
}
