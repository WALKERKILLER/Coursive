package server

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"strings"
	"sync"
	"time"
)

const (
	uiCommandWait   = 8 * time.Second
	uiCommandKeep   = 10 * time.Minute
	maxUICommands   = 256
	uiCommandClosed = "Coursive 窗口没有打开"
	// externalCommand starts the ID of every command of an external assistant.
	externalCommand = "external-"
)

// uiOutcome is what became of a command. Only the app can report done.
type uiOutcome struct {
	State  string `json:"state"`
	Reason string `json:"reason,omitempty"`
	// Views is what is shown after the command, or instead of its target.
	Views []leasedView `json:"views,omitempty"`
	// Values holds settings: those asked for, or their values before a change.
	Values json.RawMessage `json:"values,omitempty"`
}

// uiCommandRequest asks for one operation in a window of the app. The app
// checks the operation's own fields.
type uiCommandRequest struct {
	ID    string          `json:"request_id"`
	Epoch string          `json:"expected_epoch,omitempty"`
	Op    json.RawMessage `json:"op"`
}

// uiCommandEvent hands the command to the window that has the view.
type uiCommandEvent struct {
	ID       string          `json:"id"`
	View     string          `json:"view"`
	Op       json.RawMessage `json:"op"`
	Deadline int64           `json:"deadline_ms"`
	// Caller names an external assistant, so that the app can show who acts.
	Caller string `json:"caller,omitempty"`
}

// uiCommandReport is that window's answer.
type uiCommandReport struct {
	View   string          `json:"view"`
	State  string          `json:"state"`
	Reason string          `json:"reason,omitempty"`
	Values json.RawMessage `json:"values,omitempty"`
}

type uiCommand struct {
	view, epoch string
	op          []byte
	at          time.Time
	outcome     uiOutcome
	settled     chan struct{}
}

// uiCommands remembers recent commands, so repeating a request reads its
// outcome instead of acting twice.
type uiCommands struct {
	mu    sync.Mutex
	items map[string]*uiCommand
}

// committed reports whether the command took effect or may have.
func (o uiOutcome) committed() bool {
	return o.State == "" || o.State == "done" || o.State == "unchanged" || o.State == "unknown"
}

func (u *uiCommands) start(id string, c *uiCommand) (*uiCommand, bool, error) {
	u.mu.Lock()
	defer u.mu.Unlock()
	for key, old := range u.items {
		if c.at.Sub(old.at) > uiCommandKeep {
			delete(u.items, key)
		}
	}
	if old := u.items[id]; old != nil && old.outcome.committed() {
		if !bytes.Equal(old.op, c.op) || old.epoch != c.epoch {
			return nil, false, apiError{409, "这个请求编号已用于另一项操作"}
		}
		return old, false, nil
	}
	if len(u.items) >= maxUICommands {
		return nil, false, apiError{429, "应用操作过多，请稍后再试"}
	}
	if u.items == nil {
		u.items = make(map[string]*uiCommand)
	}
	u.items[id] = c
	return c, true, nil
}

// has reports whether the command is remembered.
func (u *uiCommands) has(id string) bool {
	u.mu.Lock()
	defer u.mu.Unlock()
	return u.items[id] != nil
}

// settle records the first report of the window that received the command. A
// report after the deadline still replaces unknown.
func (u *uiCommands) settle(id, view string, o uiOutcome) bool {
	u.mu.Lock()
	defer u.mu.Unlock()
	c := u.items[id]
	if c == nil || c.view != view || (c.outcome.State != "" && c.outcome.State != "unknown") {
		return false
	}
	first := c.outcome.State == ""
	c.outcome = o
	if first {
		close(c.settled)
	}
	return true
}

// wait returns what became of c. Every request with its ID waits here, so c is
// read only under the lock.
func (u *uiCommands) wait(ctx context.Context, c *uiCommand) (uiOutcome, error) {
	deadline := time.NewTimer(time.Until(c.at.Add(uiCommandWait)))
	defer deadline.Stop()
	select {
	case <-c.settled:
	case <-deadline.C:
	case <-ctx.Done():
		return uiOutcome{}, ctx.Err()
	}
	u.mu.Lock()
	defer u.mu.Unlock()
	if c.outcome.State == "" {
		c.outcome = uiOutcome{State: "unknown", Reason: "应用没有回应"}
		close(c.settled)
	}
	return c.outcome, nil
}

// commandView runs one operation in a window of the app and waits until the
// app reports what happened (docs/specs/0061-capability-gateway.md).
func (s *Server) commandView(w http.ResponseWriter, r *http.Request) (any, error) {
	var q uiCommandRequest
	if err := deskBodyLimit(w, r, &q, 16<<10); err != nil {
		return nil, err
	}
	var op struct {
		Name string `json:"op"`
	}
	if json.Unmarshal(q.Op, &op) != nil || (op.Name != "open" && op.Name != "player" && op.Name != "canvas") {
		return nil, badRequest("未知的应用操作")
	}
	if q.ID == "" || len(q.ID) > 128 || strings.HasPrefix(q.ID, externalCommand) {
		return nil, badRequest("缺少请求编号")
	}
	return s.runInView(r.Context(), q, "")
}

// runInView hands q to the window in front and returns what it reports.
func (s *Server) runInView(ctx context.Context, q uiCommandRequest, caller string) (uiOutcome, error) {
	now := time.Now()
	c, fresh, err := s.commands.start(q.ID, &uiCommand{epoch: q.Epoch, op: q.Op, at: now, settled: make(chan struct{})})
	if err != nil {
		return uiOutcome{}, err
	}
	if fresh {
		shown := s.views.snapshot(q.Epoch, now, nil)
		target := -1
		for i, v := range shown.Views {
			if v.Foreground && (q.Epoch == "" || v.Epoch == q.Epoch) {
				target = i
				break
			}
		}
		if target < 0 {
			o := uiOutcome{State: "refused", Reason: uiCommandClosed}
			if shown.State == "stale" {
				o = uiOutcome{State: "stale", Reason: "页面或选择已经改变", Views: shown.Views}
			}
			s.commands.settle(q.ID, "", o)
			return o, nil
		}
		view := shown.Views[target].id
		s.commands.deliver(c, view)
		s.Bus.Publish("ui_command", uiCommandEvent{q.ID, view, q.Op, now.Add(uiCommandWait).UnixMilli(), caller})
	}
	return s.commands.wait(ctx, c)
}

func (u *uiCommands) deliver(c *uiCommand, view string) {
	u.mu.Lock()
	defer u.mu.Unlock()
	c.view = view
}

// reportCommand is the app's account of a command it received.
func (s *Server) reportCommand(w http.ResponseWriter, r *http.Request) (any, error) {
	var q uiCommandReport
	if err := deskBodyLimit(w, r, &q, 4<<10); err != nil {
		return nil, err
	}
	switch q.State {
	case "done", "unchanged", "stale", "refused", "failed":
	default:
		return nil, badRequest("无效的操作结果")
	}
	if !uiViewID.MatchString(q.View) || len(q.Reason) > 512 {
		return nil, badRequest("无效的操作结果")
	}
	o := uiOutcome{State: q.State, Reason: q.Reason, Views: s.views.snapshot("", time.Now(), nil).Views, Values: q.Values}
	if !s.commands.settle(r.PathValue("id"), q.View, o) {
		return nil, apiError{409, "这项操作已有结果"}
	}
	return map[string]bool{"ok": true}, nil
}
