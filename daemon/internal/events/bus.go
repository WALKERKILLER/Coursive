// Package events fans out daemon events to SSE subscribers.
package events

import (
	"bytes"
	"crypto/rand"
	"encoding/json"
	"slices"
	"strconv"
	"strings"
	"sync"
)

type Event struct {
	Type string `json:"type"`
	Data any    `json:"data"`
}

// The replay window covers a short disconnection. A subscriber that misses
// more than this reloads its state instead.
const (
	keepEvents = 1024
	keepBytes  = 1 << 20
	queued     = 256

	idField = `,"id":"`
)

// Bus numbers every event of one daemon run. An event ID names that run and
// the event's position, so an ID from another run never matches.
type Bus struct {
	run string

	mu    sync.Mutex
	last  uint64   // position of the newest event
	kept  [][]byte // the newest events, ending at last
	bytes int
	subs  []chan []byte
}

func New() *Bus { return &Bus{run: rand.Text()[:12]} }

func (b *Bus) id(position uint64) string { return b.run + "-" + strconv.FormatUint(position, 10) }

func (b *Bus) Publish(typ string, data any) {
	msg, err := json.Marshal(Event{Type: typ, Data: data})
	if err != nil {
		return
	}
	b.mu.Lock()
	defer b.mu.Unlock()
	b.last++
	msg = append(msg[:len(msg)-1], idField+b.id(b.last)+`"}`...)
	b.keep(msg)
	b.subs = slices.DeleteFunc(b.subs, func(ch chan []byte) bool {
		select {
		case ch <- msg:
			return false
		default:
			// Closing tells a slow subscriber where its events stop. It
			// resumes from there without holding up the daemon.
			close(ch)
			return true
		}
	})
}

func (b *Bus) keep(msg []byte) {
	b.kept = append(b.kept, msg)
	b.bytes += len(msg)
	drop := 0
	for len(b.kept)-drop > keepEvents || b.bytes > keepBytes {
		b.bytes -= len(b.kept[drop])
		b.kept[drop] = nil
		drop++
	}
	b.kept = b.kept[drop:]
}

// Subscribe delivers events published from now on. The channel closes when the
// subscriber falls too far behind.
func (b *Bus) Subscribe() (chan []byte, func()) {
	b.mu.Lock()
	defer b.mu.Unlock()
	return b.subscribe()
}

func (b *Bus) subscribe() (chan []byte, func()) {
	ch := make(chan []byte, queued)
	b.subs = append(b.subs, ch)
	return ch, func() {
		b.mu.Lock()
		defer b.mu.Unlock()
		if i := slices.Index(b.subs, ch); i >= 0 {
			b.subs = slices.Delete(b.subs, i, i+1)
		}
	}
}

// Resumption continues a stream after the event a subscriber saw last.
type Resumption struct {
	Events chan []byte
	Stop   func()
	// Missed holds the events published since then, oldest first.
	Missed [][]byte
	// Complete is false when some of them are gone, or the ID is from another run.
	Complete bool
	// At is the ID of the newest event when the subscription began.
	At string
}

// Resume subscribes and returns what was published after the event named by
// after, with no event lost or repeated between the two.
func (b *Bus) Resume(after string) Resumption {
	b.mu.Lock()
	defer b.mu.Unlock()
	ch, stop := b.subscribe()
	r := Resumption{Events: ch, Stop: stop, At: b.id(b.last)}
	run, number, _ := strings.Cut(after, "-")
	position, err := strconv.ParseUint(number, 10, 64)
	if err != nil || run != b.run || position > b.last || b.last-position > uint64(len(b.kept)) {
		return r
	}
	r.Complete = true
	r.Missed = slices.Clone(b.kept[uint64(len(b.kept))-(b.last-position):])
	return r
}

// ID reads the ID that Publish wrote at the end of an event.
func ID(msg []byte) string {
	start := bytes.LastIndex(msg, []byte(idField)) + len(idField)
	return string(msg[start : len(msg)-2])
}
