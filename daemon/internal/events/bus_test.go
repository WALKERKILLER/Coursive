package events

import (
	"strconv"
	"strings"
	"testing"
	"testing/synctest"
)

func TestBackloggedSubscriberNeverStallsOthers(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		bus := New()
		_, slow := bus.Subscribe()
		fast, unsubscribe := bus.Subscribe()
		defer unsubscribe()
		done := make(chan struct{})
		go func() {
			for i := range 2048 {
				bus.Publish("progress", i)
				<-fast
			}
			slow()
			close(done)
		}()
		synctest.Wait()
		select {
		case <-done:
		default:
			t.Fatal("backlogged observer blocked a draining observer")
		}
	})
}

func BenchmarkFanout(b *testing.B) {
	bus := New()
	for range 32 {
		bus.Subscribe()
	}
	fast, unsubscribe := bus.Subscribe()
	defer unsubscribe()
	for i := range 256 {
		bus.Publish("progress", i)
		<-fast
	}
	b.ReportAllocs()
	for b.Loop() {
		bus.Publish("progress", 42)
		<-fast
	}
}

func BenchmarkNoSubscribers(b *testing.B) {
	bus := New()
	b.ReportAllocs()
	for b.Loop() {
		bus.Publish("progress", 42)
	}
}

func TestUnsubscribeIsIdempotent(t *testing.T) {
	bus := New()
	first, removeFirst := bus.Subscribe()
	second, removeSecond := bus.Subscribe()
	removeFirst()
	removeFirst()
	bus.Publish("progress", 42)
	if len(first) != 0 || len(second) != 1 {
		t.Fatal("unsubscribed the wrong channel")
	}
	removeSecond()
	bus.Publish("progress", 43)
	if len(second) != 1 {
		t.Fatal("last removed subscriber still received events")
	}
}

func TestResumeContinuesAfterTheLastSeenEvent(t *testing.T) {
	bus := New()
	stream, stop := bus.Subscribe()
	bus.Publish("job", `quoted ,"id":"other"`)
	seen := ID(<-stream)
	stop()
	bus.Publish("job", 2)
	bus.Publish("job", 3)

	r := bus.Resume(seen)
	defer r.Stop()
	bus.Publish("job", 4)
	if !r.Complete || len(r.Missed) != 2 || !strings.Contains(string(r.Missed[0]), `"data":2`) {
		t.Fatalf("complete=%v missed=%s", r.Complete, r.Missed)
	}
	if ID(r.Missed[1]) != r.At {
		t.Fatalf("replay ends at %s, subscription starts at %s", ID(r.Missed[1]), r.At)
	}
	if live := <-r.Events; !strings.Contains(string(live), `"data":4`) {
		t.Fatalf("live event %s", live)
	}
}

func TestResumeReportsAGapItCannotFill(t *testing.T) {
	bus := New()
	start := bus.Resume("").At
	for i := range keepEvents {
		bus.Publish("job", i)
	}
	if r := bus.Resume(start); !r.Complete || len(r.Missed) != keepEvents {
		t.Fatalf("window lost early: complete=%v missed=%d", r.Complete, len(r.Missed))
	}
	bus.Publish("job", "one more")
	for _, after := range []string{start, New().Resume("").At, bus.run + "-999999", bus.run, "nonsense"} {
		if r := bus.Resume(after); r.Complete || r.Missed != nil {
			t.Errorf("%q resumed as complete", after)
		}
	}
	bus.Publish("job", strings.Repeat("x", keepBytes))
	if len(bus.kept) != 0 || bus.bytes != 0 {
		t.Errorf("kept %d events, %d bytes past the limit", len(bus.kept), bus.bytes)
	}
}

func TestASlowSubscriberLearnsWhereItsEventsStop(t *testing.T) {
	bus := New()
	stream, stop := bus.Subscribe()
	for i := range queued + 10 {
		bus.Publish("job", i)
	}
	last := ""
	for msg := range stream {
		last = ID(msg)
	}
	stop()
	r := bus.Resume(last)
	if !r.Complete || len(r.Missed) != 10 || !strings.Contains(string(r.Missed[0]), `"data":`+strconv.Itoa(queued)) {
		t.Fatalf("complete=%v missed=%d", r.Complete, len(r.Missed))
	}
}
