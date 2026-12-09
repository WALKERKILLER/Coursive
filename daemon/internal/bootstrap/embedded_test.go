package bootstrap

import (
	"context"
	"testing"
	"time"
)

func TestEmbeddedRetainsOwnershipUntilCleanup(t *testing.T) {
	var e Embedded
	release := make(chan struct{})
	run := func(ctx context.Context, ready func(Ready, WebHostConfig)) error {
		ready(Ready{Port: 123}, WebHostConfig{})
		<-ctx.Done()
		<-release
		return nil
	}
	if info, err := e.Start(run); err != nil || info.Port != 123 {
		t.Fatal(info, err)
	}
	if e.Stop(10 * time.Millisecond) {
		t.Fatal("cleanup still owns resources")
	}
	if _, ok := e.Config(); ok {
		t.Fatal("stopping instance reported ready")
	}
	if _, err := e.Start(run); err == nil {
		t.Fatal("started a second instance")
	}
	close(release)
	if !e.Stop(time.Second) {
		t.Fatal("cleanup did not finish")
	}
	if _, err := e.Start(run); err != nil {
		t.Fatal(err)
	}
	if !e.Stop(time.Second) {
		t.Fatal("second instance did not stop")
	}
}
