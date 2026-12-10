package agent

import (
	"context"
	"net/http"
)

// AgentTransport is the server's connection to the resident assistant.
// Call is daemon-owned and includes the approved plugin action bridge.
type AgentTransport interface {
	http.Handler
	Run(context.Context)
	Status() Status
	Logs() []string
	Restart(string)
	Call(context.Context, string, string, any, any) error
}
