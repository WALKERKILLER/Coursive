package dl

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"sync/atomic"
	"testing"
	"time"
)

func TestCheckpointRequiresItsMatchingPartFile(t *testing.T) {
	const payload = "the actual recording bytes"
	const validator = `"recording-v1"`
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("ETag", validator)
		http.ServeContent(w, r, "v.mp4", time.Time{}, bytes.NewReader([]byte(payload)))
	}))
	defer server.Close()
	engine := New(server.Client().Transport, Options{MaxConns: 1})
	for _, partial := range []bool{false, true} {
		t.Run(fmt.Sprintf("short part exists %t", partial), func(t *testing.T) {
			dest := filepath.Join(t.TempDir(), "video.mp4")
			total := int64(len(payload))
			raw, err := json.Marshal(state{Total: total, Validator: validator + "|",
				Segments: []*segment{{Start: 0, End: total - 1, Pos: total}}})
			if err != nil {
				t.Fatal(err)
			}
			if err := os.WriteFile(dest+".part.json", raw, 0600); err != nil {
				t.Fatal(err)
			}
			if partial {
				if err := os.WriteFile(dest+".part", []byte("short"), 0600); err != nil {
					t.Fatal(err)
				}
			}
			if err := engine.Fetch(t.Context(), Request{URL: server.URL, Dest: dest}, nil); err != nil {
				t.Fatal(err)
			}
			if got, err := os.ReadFile(dest); err != nil || string(got) != payload {
				t.Fatalf("download accepted orphaned checkpoint: %q, %v", got, err)
			}
		})
	}
}

func TestSingleDownloadClearsPreviousRangeCheckpoint(t *testing.T) {
	const payload = "recording from a server without ranges"
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		fmt.Fprint(w, payload)
	}))
	defer server.Close()
	dest := filepath.Join(t.TempDir(), "video.mp4")
	checkpoint := dest + ".part.json"
	if err := os.WriteFile(checkpoint, []byte("old range checkpoint"), 0600); err != nil {
		t.Fatal(err)
	}
	engine := New(server.Client().Transport, Options{MaxConns: 1})
	if err := engine.Fetch(t.Context(), Request{URL: server.URL, Dest: dest}, nil); err != nil {
		t.Fatal(err)
	}
	if data, err := os.ReadFile(dest); err != nil || string(data) != payload {
		t.Fatalf("single-stream download = %q, %v", data, err)
	}
	if _, err := os.Stat(checkpoint); !os.IsNotExist(err) {
		t.Fatalf("single-stream download left the old range checkpoint: %v", err)
	}
}

func TestSegmentedRefreshAndResume(t *testing.T) {
	data := make([]byte, 9<<20+12345)
	rand.Read(data)
	var rejected atomic.Int32
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Query().Get("sig") != "good" {
			rejected.Add(1)
			w.WriteHeader(403)
			return
		}
		http.ServeContent(w, r, "v.mp4", time.Unix(0, 0), bytes.NewReader(data))
	}))
	defer srv.Close()

	e := New(http.DefaultTransport, Options{MaxConns: 6, MinChunk: 1 << 20})
	dest := filepath.Join(t.TempDir(), "out.bin")
	req := Request{URL: srv.URL + "/v.mp4?sig=stale", Dest: dest,
		Refresh: func(context.Context) (string, error) { return srv.URL + "/v.mp4?sig=good", nil }}

	// Cancel early to leave a partial download behind.
	ctx, cancel := context.WithCancel(context.Background())
	e.SetRateLimit(4 << 20)
	go func() { time.Sleep(600 * time.Millisecond); cancel() }()
	if err := e.Fetch(ctx, req, nil); err == nil {
		t.Fatal("expected cancellation")
	}
	if _, err := os.Stat(dest + ".part.json"); err != nil {
		t.Fatalf("no checkpoint: %v", err)
	}
	e.SetRateLimit(0)
	var last Progress
	if err := e.Fetch(context.Background(), req, func(p Progress) { last = p }); err != nil {
		t.Fatal(err)
	}
	got, _ := os.ReadFile(dest)
	if !bytes.Equal(got, data) {
		t.Fatal("content mismatch")
	}
	if last.Done != int64(len(data)) {
		t.Fatalf("progress %+v", last)
	}
	if rejected.Load() == 0 {
		t.Fatal("refresh path not exercised")
	}
	if _, err := os.Stat(dest + ".part.json"); !os.IsNotExist(err) {
		t.Fatal("checkpoint not cleaned")
	}
}

func TestStalledConnectionIsRedialled(t *testing.T) {
	data := make([]byte, 6<<20)
	rand.Read(data)
	var ranged, stalled atomic.Int32
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Range") != "bytes=0-0" && ranged.Add(1) <= 2 {
			// Trickle a few bytes, then hang like a degraded connection.
			stalled.Add(1)
			var start int64
			fmt.Sscanf(r.Header.Get("Range"), "bytes=%d-", &start)
			w.Header().Set("Content-Range", fmt.Sprintf("bytes %d-%d/%d", start, len(data)-1, len(data)))
			w.WriteHeader(http.StatusPartialContent)
			w.Write(data[start : start+1024])
			w.(http.Flusher).Flush()
			<-r.Context().Done()
			return
		}
		http.ServeContent(w, r, "v.mp4", time.Unix(0, 0), bytes.NewReader(data))
	}))
	defer srv.Close()

	e := New(http.DefaultTransport.(*http.Transport).Clone(), Options{MaxConns: 3, MinChunk: 1 << 20, StallWindow: 600 * time.Millisecond, StallRate: 1 << 20})
	dest := filepath.Join(t.TempDir(), "out.bin")
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	if err := e.Fetch(ctx, Request{URL: srv.URL + "/v.mp4", Dest: dest}, nil); err != nil {
		t.Fatal(err)
	}
	if got, _ := os.ReadFile(dest); !bytes.Equal(got, data) {
		t.Fatal("content mismatch")
	}
	if stalled.Load() != 2 {
		t.Fatalf("stalled handlers = %d", stalled.Load())
	}
}
