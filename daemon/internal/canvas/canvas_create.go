package canvas

import (
	"context"
	"regexp"
)

// Notebook requests carry their scope through context resolution and media jobs.
// A lecture with the same identifier still resolves through the lecture catalog.
type notebookContextKey struct{}

func StandaloneContext(ctx context.Context, id string) context.Context {
	return context.WithValue(ctx, notebookContextKey{}, id)
}

func IsStandalone(ctx context.Context, id string) bool {
	v, ok := ctx.Value(notebookContextKey{}).(string)
	return ok && id != "" && v == id
}

// Notebook identifies an independently opened vector canvas. CourseID is optional.
type Notebook struct {
	SchemaVersion int      `json:"schemaVersion,omitempty"`
	ID            string   `json:"id"`
	Title         string   `json:"title"`
	CourseID      string   `json:"course_id"`
	PackIDs       []string `json:"pack_ids,omitempty"`
	Pinned        bool     `json:"pinned,omitempty"`
	UpdatedAt     int64    `json:"updated_at,omitempty"`
}

var NotebookID = regexp.MustCompile("^[0-9a-f]{32}$")
