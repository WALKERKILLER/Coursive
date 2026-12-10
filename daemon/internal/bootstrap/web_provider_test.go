package bootstrap

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"slices"
	"strings"
	"testing"
)

// Exercise the real SDK serializers and SSE decoders without a network account.
func modelFixture(t *testing.T) string {
	t.Helper()
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/models" && r.Method == "GET" {
			w.Header().Set("Content-Type", "application/json")
			fmt.Fprint(w, `{"data":[{"id":"fixture"}]}`)
			return
		}
		key := r.Header.Get("Authorization") == "Bearer fixture-token" || r.Header.Get("X-Api-Key") == "fixture-token" ||
			r.Header.Get("X-Goog-Api-Key") == "fixture-token" || r.URL.Query().Get("key") == "fixture-token"
		if !key {
			http.Error(w, "expected fixture credential", 403)
			return
		}
		w.Header().Set("Content-Type", "text/event-stream")
		write := func(event, data string) {
			if event != "" {
				fmt.Fprintf(w, "event: %s\n", event)
			}
			fmt.Fprintf(w, "data: %s\n\n", data)
			w.(http.Flusher).Flush()
		}
		switch {
		case strings.HasSuffix(r.URL.Path, "/chat/completions"):
			var request struct {
				Tools    []json.RawMessage
				Messages []struct{ Role string }
			}
			if err := json.NewDecoder(r.Body).Decode(&request); err != nil {
				http.Error(w, "invalid fixture request", 400)
				return
			}
			if len(request.Tools) > 0 && !slices.ContainsFunc(request.Messages, func(m struct{ Role string }) bool { return m.Role == "tool" }) {
				write("", `{"id":"fixture","choices":[{"index":0,"delta":{"role":"assistant","reasoning_content":"fixture-thinking"},"finish_reason":null}]}`)
				write("", `{"id":"fixture","choices":[{"index":0,"delta":{"tool_calls":[{"index":0,"id":"call_1","type":"function","function":{"name":"list_courses","arguments":"{}"}}]},"finish_reason":"tool_calls"}]}`)
				write("", "[DONE]")
				return
			}
			write("", `{"id":"fixture","object":"chat.completion.chunk","model":"fixture","choices":[{"index":0,"delta":{"role":"assistant","content":"fixture-ok"},"finish_reason":null}]}`)
			write("", `{"id":"fixture","object":"chat.completion.chunk","model":"fixture","choices":[{"index":0,"delta":{},"finish_reason":"stop"}]}`)
			write("", "[DONE]")
		case strings.Contains(r.URL.Path, "streamGenerateContent"):
			write("", `{"candidates":[{"content":{"role":"model","parts":[{"text":"fixture-ok"}]},"finishReason":"STOP"}]}`)
		case strings.HasSuffix(r.URL.Path, "/messages"):
			write("message_start", `{"type":"message_start","message":{"id":"fixture","type":"message","role":"assistant","content":[],"model":"fixture","stop_reason":null,"usage":{"input_tokens":4,"output_tokens":0}}}`)
			write("content_block_start", `{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}`)
			write("content_block_delta", `{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"fixture-ok"}}`)
			write("content_block_stop", `{"type":"content_block_stop","index":0}`)
			write("message_delta", `{"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":2}}`)
			write("message_stop", `{"type":"message_stop"}`)
		case strings.HasSuffix(r.URL.Path, "/responses"):
			write("response.created", `{"type":"response.created","response":{"id":"fixture","model":"fixture","output":[],"status":"in_progress"}}`)
			write("response.output_item.added", `{"type":"response.output_item.added","output_index":0,"item":{"id":"msg_1","type":"message","role":"assistant","content":[]}}`)
			write("response.content_part.added", `{"type":"response.content_part.added","item_id":"msg_1","output_index":0,"content_index":0,"part":{"type":"output_text","text":""}}`)
			write("response.output_text.delta", `{"type":"response.output_text.delta","item_id":"msg_1","output_index":0,"content_index":0,"delta":"fixture-ok"}`)
			write("response.output_item.done", `{"type":"response.output_item.done","output_index":0,"item":{"id":"msg_1","type":"message","role":"assistant","content":[{"type":"output_text","text":"fixture-ok","annotations":[]}]}}`)
			write("response.completed", `{"type":"response.completed","response":{"id":"fixture","model":"fixture","status":"completed","usage":{"input_tokens":4,"output_tokens":2,"total_tokens":6}}}`)
		default:
			http.NotFound(w, r)
		}
	}))
	t.Cleanup(server.Close)
	return server.URL
}
