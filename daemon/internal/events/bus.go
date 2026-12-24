// Package events fans out daemon events to SSE subscribers.
package events

import (
	"encoding/json"
	"slices"
	"sync"
	"sync/atomic"
)

type Event struct {
	Type string `json:"type"`
	Data any    `json:"data"`
}

type Bus struct {
	mu     sync.Mutex
	subs   []chan []byte
	active atomic.Bool
}

func New() *Bus { return &Bus{} }

func (b *Bus) Publish(typ string, data any) {
	// No stream can consume this event. Avoid encoding progress snapshots
	// while the app is detached. Marshaling never holds the subscriber lock.
	if !b.active.Load() {
		return
	}
	msg, err := json.Marshal(Event{Type: typ, Data: data})
	if err != nil {
		return
	}
	b.mu.Lock()
	defer b.mu.Unlock()
	for _, ch := range b.subs {
		select {
		case ch <- msg:
		default: // slow subscriber: drop rather than block the daemon
		}
	}
}

func (b *Bus) Subscribe() (chan []byte, func()) {
	ch := make(chan []byte, 256)
	b.mu.Lock()
	b.subs = append(b.subs, ch)
	b.active.Store(true)
	b.mu.Unlock()
	return ch, func() {
		b.mu.Lock()
		if i := slices.Index(b.subs, ch); i >= 0 {
			b.subs = slices.Delete(b.subs, i, i+1)
			b.active.Store(len(b.subs) > 0)
		}
		b.mu.Unlock()
	}
}
