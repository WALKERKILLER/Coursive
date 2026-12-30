package server

import (
	"slices"
	"testing"
)

// Effects an external assistant may reach by calling a capability. The rest
// needs a card or the learner's own hand.
func TestTrustLimitsWhatExternalAssistantsCall(t *testing.T) {
	callable := map[string][]string{"ask": nil, "canvas": nil, "full": {"navigate"}}
	seen := map[string]bool{}
	for i := range capabilities {
		c := &capabilities[i]
		if seen[c.ID] || c.Title == "" || (c.Op == "") != (c.Input == nil) {
			t.Errorf("%s: repeated or incomplete", c.ID)
		}
		seen[c.ID] = true
		for trust, effects := range callable {
			allowed := c.refusal(trust) == ""
			if want := c.Op != "" && slices.Contains(effects, c.Effect); allowed != want {
				t.Errorf("%s (%s) under %s: allowed=%v", c.ID, c.Effect, trust, allowed)
			}
		}
		if c.Effect == "human" && (c.Where == "" || c.Op != "") {
			t.Errorf("%s belongs to the learner", c.ID)
		}
	}
}

func TestExternalAssistantOperatesTheWindowUnderFullTrust(t *testing.T) {
	f := newCommandFixture(t)
	call := func(key string, body map[string]any, status int) map[string]any {
		t.Helper()
		out, _ := f.tool(key, "call_capability", body, status).(map[string]any)
		return out
	}
	open := func(id string, args map[string]any) map[string]any {
		return map[string]any{"id": "app.open", "request_id": id, "args": args}
	}
	schedule := open("r1", map[string]any{"target": "schedule", "day": "2026-12-30"})

	key := f.grant()["key"].(string)
	f.show(true, "a")
	if got := call(key, schedule, 200); got["state"] != "refused" || got["reason"] == nil {
		t.Fatal("a session without full trust operated the app", got)
	}
	f.policy("full")
	key = f.grant()["key"].(string)
	commands := f.answer("done")
	got := call(key, schedule, 200)
	if got["state"] != "done" || got["request_id"] != "r1" || <-commands != testView {
		t.Fatal(got)
	}
	// The same request reads its outcome. Nothing is answering any more.
	if got = call(key, schedule, 200); got["state"] != "done" {
		t.Fatal("a repeated request ran again", got)
	}
	call(key, open("r1", map[string]any{"target": "home"}), 409)
	// Another session does not share request IDs.
	other := f.grant()["key"].(string)
	commands = f.answer("unchanged")
	if got = call(other, schedule, 200); got["state"] != "unchanged" || <-commands != testView {
		t.Fatal(got)
	}
	for name, body := range map[string]map[string]any{
		"unknown property": open("x", map[string]any{"target": "home", "op": "canvas"}),
		"unknown target":   open("x", map[string]any{"target": "shell"}),
		"bad day":          open("x", map[string]any{"target": "schedule", "day": "tomorrow"}),
		"no target":        open("x", nil),
		"range":            {"id": "player.control", "args": map[string]any{"action": "speed", "rate": 9}},
	} {
		if got := call(key, body, 400); got["error"] == nil {
			t.Errorf("%s: %v", name, got)
		}
	}
	for name, body := range map[string]map[string]any{
		"missing lecture": open("x", map[string]any{"target": "lecture", "lecture_id": "absent"}),
		"no lecture":      open("x", map[string]any{"target": "lecture"}),
		"no position":     {"id": "player.control", "args": map[string]any{"action": "seek"}},
		"tool":            {"id": "canvas.create", "args": map[string]any{}},
		"not opened yet":  {"id": "canvas.save", "args": map[string]any{}},
		"learner only":    {"id": "assistant.authority", "args": map[string]any{"mode": "full"}},
	} {
		if got := call(key, body, 200); got["state"] != "refused" || got["reason"] == nil {
			t.Errorf("%s: %v", name, got)
		}
	}
	call(key, map[string]any{"id": "no.such", "args": map[string]any{}}, 404)
	// The learner's own commands cannot take an external request's outcome.
	if got := f.command(externalCommand+"0", "", 400); got["error"] == nil {
		t.Fatal(got)
	}
}

func TestFindAndDescribeCapabilities(t *testing.T) {
	f := newAppFixture(t)
	key := f.grant()["key"].(string)
	find := func(query string) map[string]map[string]any {
		out := map[string]map[string]any{}
		for _, row := range f.tool(key, "find_capabilities", map[string]any{"query": query}, 200).(map[string]any)["capabilities"].([]any) {
			c := row.(map[string]any)
			out[c["id"].(string)] = c
		}
		return out
	}
	all := find("")
	if all["app.open"]["use"] != "call_capability" || all["canvas.create"]["use"] != "tool" ||
		all["assistant.authority"]["use"] != "learner_only" || all["assistant.authority"]["where"] == nil {
		t.Fatal(all)
	}
	if all["canvas.save"] != nil {
		t.Fatal("a capability nobody can call was offered")
	}
	if got := find("Seek PLAY"); len(got) != 1 || got["player.control"] == nil {
		t.Fatal(got)
	}
	d := f.tool(key, "describe_capability", map[string]any{"id": "player.control"}, 200).(map[string]any)
	if d["input"].(map[string]any)["required"].([]any)[0] != "action" {
		t.Fatal(d)
	}
	f.tool(key, "describe_capability", map[string]any{"id": "nothing"}, 404)
}
