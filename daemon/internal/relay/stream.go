package relay

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"net"
	"os"
	"sync"
	"time"

	"github.com/coder/websocket"
)

// stream is one meeting as a network connection.
//
// A relay on Cloudflare cannot slow a sender down; it would hold everything a
// slow reader has not taken. So the two devices agree on a window themselves:
// a sender stops when a megabyte is unread, and a reader says what it took.
type stream struct {
	ws     *websocket.Conn
	ctx    context.Context
	cancel context.CancelFunc
	where  address

	writing sync.Mutex
	mu      sync.Mutex
	moved   *sync.Cond // Something below changed.
	unread  bytes.Buffer
	taken   int // Read here and not yet acknowledged.
	credit  int // What may still be sent.
	err     error
	read    deadline
	write   deadline
}

type address string

func (address) Network() string  { return "relay" }
func (a address) String() string { return string(a) }

func newStream(ws *websocket.Conn, relay string) *stream {
	ctx, cancel := context.WithCancel(context.Background())
	s := &stream{ws: ws, ctx: ctx, cancel: cancel, where: address(relay), credit: window}
	s.moved = sync.NewCond(&s.mu)
	ws.SetReadLimit(readLimit)
	go s.receive()
	go s.stayAlive()
	return s
}

func (s *stream) receive() {
	for {
		kind, data, err := s.ws.Read(s.ctx)
		if err != nil {
			if code := websocket.CloseStatus(err); code == websocket.StatusNormalClosure || code == websocket.StatusGoingAway {
				err = io.EOF
			}
			s.fail(err)
			return
		}
		s.mu.Lock()
		if kind == websocket.MessageBinary {
			if s.unread.Len()+s.taken+len(data) > window {
				err = errors.New("relay: the other device ignored the window")
			} else {
				s.unread.Write(data)
			}
		} else {
			var in signal
			if json.Unmarshal(data, &in) != nil || in.Ack < 0 || in.Ack > window-s.credit {
				err = errors.New("relay: unexpected message")
			} else {
				s.credit += in.Ack
			}
		}
		s.moved.Broadcast()
		s.mu.Unlock()
		if err != nil {
			s.fail(err)
			return
		}
	}
}

// stayAlive notices a dead path to the relay, and keeps routers and proxies
// from dropping a quiet one. Cloudflare answers pings without waking the relay.
func (s *stream) stayAlive() {
	for {
		select {
		case <-s.ctx.Done():
			return
		case <-time.After(pingEvery):
		}
		if err := ping(s.ctx, s.ws); err != nil {
			s.fail(err)
			return
		}
	}
}

func ping(ctx context.Context, ws *websocket.Conn) error {
	ctx, cancel := context.WithTimeout(ctx, meetLimit)
	defer cancel()
	return ws.Ping(ctx)
}

func (s *stream) fail(err error) {
	s.mu.Lock()
	first := s.err == nil
	if first {
		s.err = err
	}
	s.moved.Broadcast()
	s.mu.Unlock()
	if first {
		go func() {
			_ = s.ws.Close(websocket.StatusNormalClosure, "")
			s.cancel()
		}()
	}
}

func (s *stream) Read(p []byte) (int, error) {
	s.mu.Lock()
	for s.unread.Len() == 0 {
		if s.read.passed() {
			s.mu.Unlock()
			return 0, os.ErrDeadlineExceeded
		}
		if s.err != nil {
			s.mu.Unlock()
			return 0, s.err
		}
		s.moved.Wait()
	}
	n, _ := s.unread.Read(p)
	s.taken += n
	ack := 0
	if s.taken >= ackEvery {
		ack, s.taken = s.taken, 0
	}
	s.mu.Unlock()
	if ack > 0 {
		raw, _ := json.Marshal(signal{Ack: ack})
		_ = s.ws.Write(s.ctx, websocket.MessageText, raw) // A failure also ends receive.
	}
	return n, nil
}

func (s *stream) Write(p []byte) (int, error) {
	s.writing.Lock()
	defer s.writing.Unlock()
	sent := 0
	for sent < len(p) {
		s.mu.Lock()
		for s.credit == 0 && s.err == nil && !s.write.passed() {
			s.moved.Wait()
		}
		err, until := s.err, s.write.at
		if s.write.passed() {
			err = os.ErrDeadlineExceeded
		}
		n := min(len(p)-sent, s.credit, maxMessage)
		if err == nil {
			s.credit -= n
		}
		s.mu.Unlock()
		if errors.Is(err, io.EOF) {
			err = io.ErrClosedPipe
		}
		if err != nil {
			return sent, err
		}
		ctx, cancel := s.ctx, context.CancelFunc(func() {})
		if !until.IsZero() {
			ctx, cancel = context.WithDeadline(ctx, until)
		}
		err = s.ws.Write(ctx, websocket.MessageBinary, p[sent:sent+n])
		cancel()
		if err != nil {
			s.fail(err)
			return sent, err
		}
		sent += n
	}
	return sent, nil
}

func (s *stream) Close() error {
	s.fail(net.ErrClosed)
	return nil
}

// Done is closed when the connection has ended.
func (s *stream) Done() <-chan struct{} { return s.ctx.Done() }

func (s *stream) LocalAddr() net.Addr  { return s.where }
func (s *stream) RemoteAddr() net.Addr { return s.where }

func (s *stream) SetDeadline(t time.Time) error {
	_ = s.SetReadDeadline(t)
	return s.SetWriteDeadline(t)
}
func (s *stream) SetReadDeadline(t time.Time) error  { return s.set(&s.read, t) }
func (s *stream) SetWriteDeadline(t time.Time) error { return s.set(&s.write, t) }

func (s *stream) set(d *deadline, t time.Time) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if d.timer != nil {
		d.timer.Stop()
	}
	*d = deadline{at: t}
	if !t.IsZero() {
		d.timer = time.AfterFunc(time.Until(t), func() {
			s.mu.Lock()
			defer s.mu.Unlock()
			s.moved.Broadcast()
		})
	}
	s.moved.Broadcast()
	return nil
}

type deadline struct {
	at    time.Time
	timer *time.Timer
}

func (d *deadline) passed() bool { return !d.at.IsZero() && !time.Now().Before(d.at) }
