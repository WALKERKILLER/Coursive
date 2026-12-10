package agent

import (
	"bufio"
	"context"
	"errors"
	"io"
	"io/fs"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"golang.org/x/net/websocket"
)

func TestWebTransportStreamsAndReconnects(t *testing.T) {
	transport := &WebTransport{HostKey: "fixture-key", Token: "fixture-token"}
	mux := http.NewServeMux()
	mux.HandleFunc("/_ipad/connect", transport.Connect)
	mux.Handle("/agent/", transport)
	server := httptest.NewUnstartedServer(mux)
	transport.Origin = "http://" + server.Listener.Addr().String()
	server.Start()
	defer server.Close()
	dial := func(key string) *websocket.Conn {
		t.Helper()
		peer, err := websocket.Dial(strings.Replace(server.URL, "http:", "ws:", 1)+"/_ipad/connect", "", server.URL)
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { peer.Close() })
		peer.SetDeadline(time.Now().Add(8 * time.Second))
		if err = websocket.JSON.Send(peer, webFrame{Kind: "ready", Key: key}); err != nil {
			t.Fatal(err)
		}
		return peer
	}
	var frame webFrame
	if err := websocket.JSON.Receive(dial("wrong"), &frame); err == nil {
		t.Fatal("accepted untrusted host")
	}
	ready := func() {
		t.Helper()
		deadline := time.Now().Add(2 * time.Second)
		for transport.Status().State != "ready" {
			if time.Now().After(deadline) {
				t.Fatal("no host")
			}
			time.Sleep(time.Millisecond)
		}
	}
	receive := func(peer *websocket.Conn) webFrame {
		t.Helper()
		var f webFrame
		if err := websocket.JSON.Receive(peer, &f); err != nil {
			t.Fatal(err)
		}
		return f
	}
	send := func(peer *websocket.Conn, f webFrame) {
		t.Helper()
		if err := websocket.JSON.Send(peer, f); err != nil {
			t.Fatal(err)
		}
	}
	peer := dial(transport.HostKey)
	ready()
	request := func(ctx context.Context) <-chan *http.Response {
		out := make(chan *http.Response, 1)
		go func() {
			req, _ := http.NewRequestWithContext(ctx, "POST", server.URL+"/agent/chat", strings.NewReader("{}"))
			res, _ := server.Client().Do(req)
			out <- res
		}()
		return out
	}
	ctx, cancel := context.WithTimeout(t.Context(), 5*time.Second)
	defer cancel()
	response := request(ctx)
	f := receive(peer)
	if f.Path != "/chat" || string(f.Body) != "{}" {
		t.Fatalf("unexpected request %v", f)
	}
	send(peer, webFrame{ID: f.ID, Kind: "headers", Status: 200, Type: "text/event-stream"})
	send(peer, webFrame{ID: f.ID, Kind: "data", Body: []byte("data: first\n\n")})
	res := <-response
	if res == nil {
		t.Fatal("stream not opened")
	}
	reader := bufio.NewReader(res.Body)
	line, err := reader.ReadString('\n')
	if err != nil || line != "data: first\n" {
		t.Fatal(line, err)
	}
	cancel()
	res.Body.Close()
	if end := receive(peer); end.Kind != "cancel" || end.ID != f.ID {
		t.Fatal(end)
	}
	response = request(t.Context())
	receive(peer)
	peer.Close()
	if res := <-response; res == nil {
		t.Fatal("missing disconnected response")
	} else {
		res.Body.Close()
		if res.StatusCode != 503 {
			t.Fatal(res.StatusCode)
		}
	}
	peer = dial(transport.HostKey)
	ready()
	response = request(t.Context())
	f = receive(peer)
	send(peer, webFrame{ID: f.ID, Kind: "headers", Status: 200, Type: "text/plain"})
	send(peer, webFrame{ID: f.ID, Kind: "data", Body: []byte("recovered")})
	send(peer, webFrame{ID: f.ID, Kind: "end"})
	res = <-response
	if res == nil {
		t.Fatal("missing recovered response")
	}
	data, err := io.ReadAll(res.Body)
	res.Body.Close()
	if string(data) != "recovered" || err != nil {
		t.Fatal(string(data), err)
	}
}

func TestWebStorageBoundaries(t *testing.T) {
	root := t.TempDir()
	storage, err := OpenHostStorage(root, t.TempDir(), t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer storage.Close()
	for _, path := range []string{"/library/a", "/bundled/a", "/agent/../a", "/agent", "/private/a"} {
		if _, err = storage.apply(fileRequest{Op: "write", Path: path}); !errors.Is(err, fs.ErrPermission) {
			t.Fatal(path, err)
		}
	}
	if _, err = storage.apply(fileRequest{Op: "write", Path: "/agent/prefs", Bytes: []byte("first")}); err != nil {
		t.Fatal(err)
	}
	if _, err = storage.apply(fileRequest{Op: "write", Path: "/agent/prefs", Bytes: []byte("second"), Exclusive: true}); !errors.Is(err, fs.ErrExist) {
		t.Fatal(err)
	}
	value, err := storage.apply(fileRequest{Op: "read", Path: "/agent/prefs"})
	if err != nil || string(value.([]byte)) != "first" {
		t.Fatal(value, err)
	}
	outside := t.TempDir()
	if err = os.Symlink(outside, filepath.Join(root, "link")); err != nil {
		t.Skip("symlinks unavailable")
	}
	if _, err = storage.apply(fileRequest{Op: "write", Path: "/agent/link/test"}); err == nil {
		t.Fatal("wrote outside root")
	}
}
