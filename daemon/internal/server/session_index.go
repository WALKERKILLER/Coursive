package server

import (
	"crypto/subtle"
	"net/http"
	"strings"
	"unicode"
)

// The host supplies one session edit. Imported entries and unknown legacy fields
// on unrelated sessions are retained by reading the current index under the lock.
func (s *Server) editSessionIndex(_ http.ResponseWriter, r *http.Request) (any, error) {
	if s.SessionIndexKey == "" || subtle.ConstantTimeCompare([]byte(s.SessionIndexKey), []byte(r.Header.Get("X-Coursive-Session-Index"))) != 1 {
		return nil, apiError{http.StatusForbidden, "host credential required"}
	}
	id := r.PathValue("id")
	if id == "" || len(id) > 256 || strings.ContainsAny(id, "/\\") || strings.IndexFunc(id, unicode.IsControl) >= 0 {
		return nil, badRequest("invalid session id")
	}
	var value map[string]any
	if r.Method == http.MethodPut {
		var in struct {
			Kind   string `json:"kind"`
			Course string `json:"course_id"`
		}
		if err := decode(r, &in); err != nil {
			return nil, err
		}
		switch in.Kind {
		case "chat", "bot", "course", "task":
		default:
			return nil, badRequest("invalid session kind")
		}
		value = map[string]any{"kind": in.Kind}
		if in.Course != "" {
			value["course_id"] = in.Course
		}
	}
	return ok(), s.Data.SetSessionMetadata(r.Context(), id, value)
}
