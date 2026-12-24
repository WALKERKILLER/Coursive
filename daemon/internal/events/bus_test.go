package events

import (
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
