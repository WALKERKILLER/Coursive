package server

import (
	"bytes"
	"encoding/json"
	"net/http"
)

// agentEvents are the event types the agent host may publish: scheduled task
// progress (docs/specs/0003-scheduled-agent-tasks.md), plugin notices
// (docs/specs/0004-plugin-platform.md) and the bot's memory runs
// (docs/specs/0007-resident-bot-and-course-agents.md).
var agentEvents = map[string]bool{"agent_task": true, "plugin_event": true, "bot_event": true, "assistant_card": true}

// agentEvent relays agent host events to app clients over the event bus.
func (s *Server) agentEvent(_ http.ResponseWriter, r *http.Request) (any, error) {
	var in struct {
		Type string          `json:"type"`
		Data json.RawMessage `json:"data"`
	}
	if err := decode(r, &in); err != nil {
		return nil, err
	}
	if !agentEvents[in.Type] {
		return nil, badRequest("type 只能是 agent_task、plugin_event、bot_event 或 assistant_card")
	}
	if len(in.Data) > 64<<10 {
		return nil, badRequest("data 过大")
	}
	// The request decoder validated the JSON. Keep nested numbers intact on the bus.
	data := bytes.TrimSpace(in.Data)
	if len(data) == 0 || data[0] != '{' {
		return nil, badRequest("data 应为对象")
	}
	s.Bus.Publish(in.Type, in.Data)
	return ok(), nil
}
