package server

import (
	"encoding/json"
	"testing"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/events"
)

type commandFixture struct {
	*appFixture
	stream events.Resumption
}

func newCommandFixture(t *testing.T) *commandFixture {
	f := &commandFixture{appFixture: newAppFixture(t)}
	if f.server.Bus == nil {
		f.server.Bus = events.New()
	}
	f.stream = f.server.Bus.Resume("")
	t.Cleanup(f.stream.Stop)
	return f
}

func (f *commandFixture) show(foreground bool, card string) string {
	return f.call("PUT", "/api/ui/views/"+testView, f.server.Token, map[string]any{
		"page": "canvas", "foreground": foreground, "canvas_id": "c1", "selected_cards": []string{card},
	}, 200).(map[string]any)["epoch"].(string)
}

// answer plays the app: it reports state for the next command it receives.
func (f *commandFixture) answer(state string) <-chan string {
	got := make(chan string, 1)
	go func() {
		for raw := range f.stream.Events {
			var e struct {
				Type string
				Data struct{ ID, View string }
			}
			if json.Unmarshal(raw, &e) == nil && e.Type == "ui_command" {
				f.call("POST", "/api/ui/commands/"+e.Data.ID+"/ack", f.server.Token,
					map[string]string{"view": e.Data.View, "state": state}, 200)
				got <- e.Data.View
				return
			}
		}
	}()
	return got
}

func (f *commandFixture) command(id, epoch string, status int) map[string]any {
	f.t.Helper()
	body := map[string]any{"request_id": id, "op": map[string]string{"op": "open", "target": "home"}}
	if epoch != "" {
		body["expected_epoch"] = epoch
	}
	out, _ := f.call("POST", "/api/ui/commands", f.server.Token, body, status).(map[string]any)
	return out
}

func TestCommandReturnsWhatTheWindowReported(t *testing.T) {
	f := newCommandFixture(t)
	if got := f.command("closed", "", 200); got["state"] != "refused" || got["reason"] != uiCommandClosed {
		t.Fatal("a command ran without a window", got)
	}
	f.show(false, "a")
	if got := f.command("hidden", "", 200); got["state"] != "refused" {
		t.Fatal("a hidden window took a command", got)
	}
	epoch := f.show(true, "a")
	seen := f.answer("done")
	got := f.command("one", epoch, 200)
	if got["state"] != "done" || len(got["views"].([]any)) != 1 || <-seen != testView {
		t.Fatal(got)
	}
	// The app is no longer listening, so an answer can only be the first one.
	if again := f.command("one", epoch, 200); again["state"] != "done" {
		t.Fatal(again)
	}
	f.command("one", "", 409)
	f.show(true, "b")
	if got := f.command("two", epoch, 200); got["state"] != "stale" || len(got["views"].([]any)) != 1 {
		t.Fatal("a command reached a view the learner had left", got)
	}
	// Nothing was committed, so the same request may run on the current view.
	seen = f.answer("refused")
	if got := f.command("two", "", 200); got["state"] != "refused" {
		t.Fatal(got)
	}
	<-seen
}

func TestCommandWithoutAnAnswerIsUnknown(t *testing.T) {
	var commands uiCommands
	c := &uiCommand{view: testView, op: []byte(`{}`), at: time.Now().Add(-uiCommandWait), settled: make(chan struct{})}
	if _, fresh, err := commands.start("id", c); err != nil || !fresh {
		t.Fatal(fresh, err)
	}
	if commands.settle("id", "another", uiOutcome{State: "done"}) {
		t.Fatal("another window answered")
	}
	if o, err := commands.wait(t.Context(), c); err != nil || o.State != "unknown" {
		t.Fatal("the deadline was ignored", o, err)
	}
	if !commands.settle("id", testView, uiOutcome{State: "done"}) {
		t.Fatal("a late report was lost")
	}
	if o, err := commands.wait(t.Context(), c); err != nil || o.State != "done" {
		t.Fatal("a repeated request read the old outcome", o, err)
	}
	if commands.settle("id", testView, uiOutcome{State: "failed"}) {
		t.Fatal("a report replaced the outcome")
	}
}

// Two requests with one ID wait for the same command, one of them while the
// other is still handing it to a window.
func TestRepeatedCommandWaitsWithoutARace(t *testing.T) {
	var commands uiCommands
	pending := func() *uiCommand {
		return &uiCommand{op: []byte(`{}`), at: time.Now().Add(20*time.Millisecond - uiCommandWait), settled: make(chan struct{})}
	}
	first, fresh, err := commands.start("id", pending())
	if err != nil || !fresh {
		t.Fatal(err)
	}
	repeated := make(chan uiOutcome)
	go func() {
		c, fresh, err := commands.start("id", pending())
		if err != nil || fresh {
			t.Error("the repeated request started a second command", err)
		}
		o, _ := commands.wait(t.Context(), c)
		repeated <- o
	}()
	time.Sleep(5 * time.Millisecond)
	commands.deliver(first, testView)
	o, err := commands.wait(t.Context(), first)
	if again := <-repeated; err != nil || o.State != "unknown" || again.State != "unknown" {
		t.Fatal(o, again, err)
	}
}

func TestCommandsAreForTheOwnerAndTheAppsOwnActions(t *testing.T) {
	f := newCommandFixture(t)
	f.show(true, "a")
	body := map[string]any{"request_id": "x", "op": map[string]string{"op": "open", "target": "home"}}
	f.call("POST", "/api/ui/commands", f.server.ScheduledToken, body, 403)
	f.call("POST", "/api/ui/commands", f.grant()["key"].(string), body, 401)
	for _, op := range []any{nil, "open", map[string]string{"op": "prefs"}, map[string]string{"op": "shell"}} {
		f.call("POST", "/api/ui/commands", f.server.Token, map[string]any{"request_id": "x", "op": op}, 400)
	}
	f.call("POST", "/api/ui/commands/x/ack", f.server.Token, map[string]string{"view": testView, "state": "unknown"}, 400)
	f.call("POST", "/api/ui/commands/x/ack", f.server.Token, map[string]string{"view": testView, "state": "done"}, 409)
}
