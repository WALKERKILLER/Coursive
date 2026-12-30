package relay

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/json"
	"io"
	"net/http"
	"strings"
	"sync"

	"github.com/coder/websocket"
)

// maxGuests is how many devices may be with one host at a time. A device
// normally holds one or two connections.
const maxGuests = 32

// Server is the relay for a computer that is always on. The one for
// Cloudflare is in relay/cloudflare and passes the same tests.
type Server struct {
	// Key is what a host must know to use this relay. Empty lets anyone.
	Key string

	mu    sync.Mutex
	rooms map[string]*room
}

// room is one host and the devices that are with it or wait for it.
type room struct {
	host    *websocket.Conn
	guests  int
	waiting map[string]chan *websocket.Conn
}

func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	path := strings.Split(strings.Trim(r.URL.Path, "/"), "/")
	switch {
	case r.Method != http.MethodGet:
		w.WriteHeader(http.StatusMethodNotAllowed)
	case r.URL.Path == "/":
		_, _ = io.WriteString(w, "Coursive relay\n")
	case len(path) == 3 && path[0] == "v1" && path[1] == "guest" && validRoom(path[2]):
		s.guest(w, r, path[2])
	case len(path) == 3 && path[0] == "v1" && path[1] == "host" && validRoom(path[2]):
		if s.owner(w, r, path[2]) {
			s.host(w, r, path[2])
		}
	case len(path) == 4 && path[0] == "v1" && path[1] == "accept" && validRoom(path[2]):
		if s.owner(w, r, path[2]) {
			s.accept(w, r, path[2], path[3])
		}
	default:
		w.WriteHeader(http.StatusNotFound)
	}
}

// owner admits a host that knows the relay's key and its room's secret.
func (s *Server) owner(w http.ResponseWriter, r *http.Request, room string) bool {
	given, want := sha256.Sum256([]byte(r.Header.Get("Authorization"))), sha256.Sum256([]byte("Bearer "+s.Key))
	if s.Key != "" && subtle.ConstantTimeCompare(given[:], want[:]) != 1 {
		w.WriteHeader(http.StatusUnauthorized)
		return false
	}
	if Room(r.Header.Get(secretHeader)) != room {
		w.WriteHeader(http.StatusForbidden)
		return false
	}
	return true
}

func upgrade(w http.ResponseWriter, r *http.Request) *websocket.Conn {
	// No page has a reason to be here, so the default origin check stays.
	c, err := websocket.Accept(w, r, &websocket.AcceptOptions{CompressionMode: websocket.CompressionDisabled})
	if err != nil {
		return nil
	}
	c.SetReadLimit(readLimit)
	return c
}

func tell(c *websocket.Conn, what signal) error {
	raw, _ := json.Marshal(what)
	ctx, cancel := context.WithTimeout(context.Background(), meetLimit)
	defer cancel()
	return c.Write(ctx, websocket.MessageText, raw)
}

// host keeps the connection on which a device hears that another one knocks.
// The newest one wins: after a network change the relay may still hold the old.
func (s *Server) host(w http.ResponseWriter, r *http.Request, name string) {
	c := upgrade(w, r)
	if c == nil {
		return
	}
	s.mu.Lock()
	if s.rooms == nil {
		s.rooms = map[string]*room{}
	}
	here := s.rooms[name]
	if here == nil {
		here = &room{waiting: map[string]chan *websocket.Conn{}}
		s.rooms[name] = here
	}
	old := here.host
	here.host = c
	s.mu.Unlock()
	if old != nil {
		go func() { _ = old.Close(closeReplaced, "replaced") }()
	}
	// Serves pings until the host leaves. It has nothing to say here.
	<-c.CloseRead(context.Background()).Done()
	_ = c.CloseNow()
	s.mu.Lock()
	if here.host == c {
		here.host = nil
	}
	s.tidy(name, here)
	s.mu.Unlock()
}

func (s *Server) tidy(name string, here *room) {
	if here.host == nil && here.guests == 0 && s.rooms[name] == here {
		delete(s.rooms, name)
	}
}

func (s *Server) guest(w http.ResponseWriter, r *http.Request, name string) {
	id, met := rand.Text(), make(chan *websocket.Conn, 1)
	s.mu.Lock()
	here := s.rooms[name]
	status := 0
	if here == nil || here.host == nil {
		status = http.StatusNotFound
	} else if here.guests >= maxGuests {
		status = http.StatusTooManyRequests
	}
	if status != 0 {
		s.mu.Unlock()
		w.WriteHeader(status)
		return
	}
	host := here.host
	here.guests++
	here.waiting[id] = met
	s.mu.Unlock()
	taken := false
	defer func() {
		s.mu.Lock()
		_, unclaimed := here.waiting[id]
		delete(here.waiting, id)
		here.guests--
		s.tidy(name, here)
		s.mu.Unlock()
		if !unclaimed && !taken { // The host is on its way, too late.
			go func() {
				if late := <-met; late != nil {
					_ = late.CloseNow()
				}
			}()
		}
	}()
	c := upgrade(w, r)
	if c == nil {
		return
	}
	defer func() { _ = c.CloseNow() }()
	if tell(host, signal{Open: id}) != nil {
		return
	}
	ctx, cancel := context.WithTimeout(context.Background(), meetLimit)
	defer cancel()
	select {
	case <-ctx.Done():
	case other := <-met:
		taken = true
		if other == nil {
			return
		}
		if tell(c, signal{Ready: true}) == nil {
			join(c, other)
		}
		_ = other.CloseNow()
	}
}

func (s *Server) accept(w http.ResponseWriter, r *http.Request, name, id string) {
	s.mu.Lock()
	var met chan *websocket.Conn
	if here := s.rooms[name]; here != nil {
		met = here.waiting[id]
		delete(here.waiting, id) // One host connection per guest.
	}
	s.mu.Unlock()
	if met == nil {
		w.WriteHeader(http.StatusNotFound)
		return
	}
	met <- upgrade(w, r) // Also when it failed, because the guest waits for it.
}

// join copies messages both ways until either side leaves. Reading the next
// message only after the last was written slows a sender to its reader.
func join(a, b *websocket.Conn) {
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	var both sync.WaitGroup
	copyAll := func(to, from *websocket.Conn) {
		for {
			kind, data, err := from.Read(ctx)
			if err != nil {
				_ = to.Close(websocket.StatusNormalClosure, "")
				return
			}
			if to.Write(ctx, kind, data) != nil {
				_ = from.Close(websocket.StatusNormalClosure, "")
				return
			}
		}
	}
	both.Go(func() { copyAll(a, b) })
	both.Go(func() { copyAll(b, a) })
	both.Wait()
}
