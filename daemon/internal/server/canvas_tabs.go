package server

import (
	"net/http"
)

func (s *Server) canvasTabs(_ http.ResponseWriter, r *http.Request) (any, error) {
	id := r.PathValue("id")
	if r.Method == http.MethodGet {
		out, err := s.Lib.CanvasTabs(r.Context(), id)
		return out, materialError(err)
	}
	var req struct {
		Title string `json:"title"`
	}
	if err := decodeStrict(r.Body, 8192, &req); err != nil {
		return nil, badRequest("无效的分页名称")
	}
	out, err := s.Lib.CreateCanvasTab(r.Context(), id, req.Title)
	if err == nil {
		s.Bus.Publish("canvas_tabs_changed", map[string]string{"canvas_id": id})
	}
	return out, materialError(err)
}

func (s *Server) courseCanvasHome(_ http.ResponseWriter, r *http.Request) (any, error) {
	out, err := s.Lib.CourseCanvasHome(r.Context(), r.PathValue("id"))
	return out, materialError(err)
}
