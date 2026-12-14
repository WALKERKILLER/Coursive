package server

import (
	"github.com/walkerkiller/coursive/daemon/internal/library"
	"net/http"
)

func (s *Server) spaces(_ http.ResponseWriter, r *http.Request) (any, error) {
	var action library.SpaceAction
	if r.Method == "POST" {
		if err := decodeStrict(r.Body, 4096, &action); err != nil || action.Action == "" {
			return nil, badRequest("Invalid space action")
		}
	}
	owners := map[string]library.SessionOwner{}
	if s.Data != nil {
		sessions, err := s.Data.SessionOwners(r.Context())
		if err != nil {
			return nil, err
		}
		for id, m := range sessions {
			if m["kind"] != "chat" && m["kind"] != "course" && m["kind"] != "canvas" {
				continue
			}
			course, _ := m["course_id"].(string)
			canvas, _ := m["canvas_id"].(string)
			owners[id] = library.SessionOwner{Course: course, Canvas: canvas}
		}
	}
	out, err := s.Lib.Spaces(r.Context(), owners, r.PathValue("id"), action)
	if err != nil {
		return nil, materialError(err)
	}
	return out, nil
}
