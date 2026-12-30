package server

import (
	"context"
	"encoding/json"
	"errors"
	"net/http/httptest"
	"strings"
	"testing"
	"testing/synctest"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/events"
)

type eventRecorder struct {
	*httptest.ResponseRecorder
	deadline time.Time
	broken   bool
}

func (w *eventRecorder) SetWriteDeadline(d time.Time) error { w.deadline = d; return nil }
func (w *eventRecorder) FlushError() error {
	if !w.deadline.After(time.Now()) {
		return errors.New("unbounded write")
	}
	if w.broken {
		return errors.New("lost client")
	}
	w.Flush()
	return nil
}
func TestStreamEventsReleasesBrokenSubscribers(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		ctx, cancel := context.WithCancel(t.Context())
		defer cancel()
		bus := events.New()
		recorder := &eventRecorder{ResponseRecorder: httptest.NewRecorder()}
		done := make(chan struct{})
		go func() {
			defer close(done)
			StreamEvents(recorder, httptest.NewRequestWithContext(ctx, "GET", "/api/events", nil), bus, func() map[string]any { return map[string]any{"id": "test"} })
		}()
		synctest.Wait()
		if !recorder.Flushed || recorder.Body.String() != "data: {\"data\":{\"id\":\"test\"},\"id\":\""+bus.Resume("").At+"\",\"type\":\"hello\"}\n\n" {
			t.Fatalf("unexpected hello %q", recorder.Body.String())
		}
		if !recorder.deadline.IsZero() {
			t.Fatal("deadline persisted between writes")
		}
		recorder.broken = true
		bus.Publish("progress", 1)
		synctest.Wait()
		select {
		case <-done:
		default:
			t.Error("kept streaming after flush failed")
		}
	})
}

// blockingRecorder holds every write until the test lets it through.
type blockingRecorder struct {
	*eventRecorder
	gate chan struct{}
}

func (w *blockingRecorder) FlushError() error {
	<-w.gate
	return w.eventRecorder.FlushError()
}

func streamed(t *testing.T, body string) (types []string, last string) {
	t.Helper()
	for frame := range strings.SplitSeq(strings.TrimSpace(body), "\n\n") {
		var e struct{ Type, ID string }
		if err := json.Unmarshal([]byte(strings.TrimPrefix(frame, "data: ")), &e); err != nil {
			t.Fatalf("%q: %v", frame, err)
		}
		types = append(types, e.Type)
		if e.ID != "" {
			last = e.ID
		}
	}
	return types, last
}

func TestStreamEventsResumesOrAsksForAReload(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		bus := events.New()
		read := func(after string) ([]string, string) {
			ctx, cancel := context.WithCancel(t.Context())
			recorder := &eventRecorder{ResponseRecorder: httptest.NewRecorder()}
			done := make(chan struct{})
			go func() {
				defer close(done)
				StreamEvents(recorder, httptest.NewRequestWithContext(ctx, "GET", "/api/events?after="+after, nil), bus, func() map[string]any { return nil })
			}()
			synctest.Wait()
			cancel()
			<-done
			return streamed(t, recorder.Body.String())
		}
		_, position := read("")
		bus.Publish("job", 1)
		bus.Publish("notes_changed", nil)
		types, caughtUp := read(position)
		if strings.Join(types, " ") != "hello job notes_changed" {
			t.Fatalf("resumed with %v", types)
		}
		if types, _ := read(caughtUp); strings.Join(types, " ") != "hello" {
			t.Fatalf("repeated %v", types)
		}
		types, fresh := read("anotherrun-7")
		if strings.Join(types, " ") != "hello resync" || fresh != caughtUp {
			t.Fatalf("after a restart: %v at %s", types, fresh)
		}
	})
}

func TestStreamEventsRecoversAClientThatStalls(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		for _, c := range []struct {
			events int
			resync bool
		}{{600, false}, {3000, true}} {
			ctx, cancel := context.WithCancel(t.Context())
			bus := events.New()
			recorder := &blockingRecorder{&eventRecorder{ResponseRecorder: httptest.NewRecorder()}, make(chan struct{})}
			done := make(chan struct{})
			go func() {
				defer close(done)
				StreamEvents(recorder, httptest.NewRequestWithContext(ctx, "GET", "/api/events", nil), bus, func() map[string]any { return nil })
			}()
			synctest.Wait()
			for i := range c.events {
				bus.Publish("job", i)
			}
			close(recorder.gate)
			synctest.Wait()
			types, last := streamed(t, recorder.Body.String())
			if last != bus.Resume("").At {
				t.Errorf("%d events: stopped at %s", c.events, last)
			}
			if got := types[len(types)-1] == "resync"; got != c.resync || !c.resync && len(types) != c.events+1 {
				t.Errorf("%d events: %d frames, resync=%v", c.events, len(types), got)
			}
			cancel()
			<-done
		}
	})
}
