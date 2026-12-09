package bootstrap

import (
	"context"
	"fmt"
	"net/http"
	"testing"
	"time"
)

func TestEmbeddedRestartOnSameLibrary(t *testing.T) {
	opts := Options{Library: t.TempDir(), DataDir: t.TempDir(), Addr: "127.0.0.1:0"}
	var previous string
	for range 2 {
		ctx, cancel := context.WithTimeout(t.Context(), 10*time.Second)
		done := make(chan error, 1)
		started := make(chan Ready, 1)
		go func() { done <- Run(ctx, opts, func(r Ready) { started <- r }) }()
		var info Ready
		select {
		case err := <-done:
			cancel()
			t.Fatalf("failed before ready: %v", err)
		case <-ctx.Done():
			cancel()
			t.Fatal("startup timed out")
		case info = <-started:
		}
		if info.Token == "" || info.Token == previous || info.Library != opts.Library || info.Data != opts.DataDir || info.Version == "" {
			cancel()
			t.Fatal("incorrect instance metadata")
		}
		previous = info.Token
		req, err := http.NewRequestWithContext(ctx, http.MethodGet, fmt.Sprintf("http://127.0.0.1:%d/api/health", info.Port), nil)
		if err != nil {
			cancel()
			t.Fatal(err)
		}
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			cancel()
			t.Fatal(err)
		}
		resp.Body.Close()
		cancel()
		if resp.StatusCode != http.StatusOK {
			t.Fatalf("health response %v", resp.StatusCode)
		}
		select {
		case err := <-done:
			if err != nil {
				t.Fatal(err)
			}
		case <-time.After(10 * time.Second):
			t.Fatal("shutdown did not release library")
		}
	}
}
