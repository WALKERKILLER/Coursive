package server

import (
	"encoding/json"
	"github.com/walkerkiller/coursive/daemon/internal/library"
	"net/http"
	"strconv"
)

func (s *Server) canvasMemory(w http.ResponseWriter, r *http.Request) (any, error) {
	var next *library.StudyMemory
	var patch json.RawMessage
	var err error
	switch r.Method {
	case http.MethodPut:
		next = &library.StudyMemory{}
		err = json.NewDecoder(http.MaxBytesReader(w, r.Body, 4<<20)).Decode(next)
	case http.MethodPatch:
		err = json.NewDecoder(http.MaxBytesReader(w, r.Body, 128<<10)).Decode(&patch)
	}
	if err != nil {
		return nil, badRequest("记忆数据无效")
	}
	m, err := s.Lib.CanvasMemory(r.Context(), r.PathValue("id"), next, r.PathValue("card"), patch)
	if err == nil && r.Method != http.MethodGet {
		s.Bus.Publish("canvas_changed", map[string]string{"canvas_id": m.CanvasID})
	}
	return m, studyError(err)
}

func (s *Server) forkCard(w http.ResponseWriter, r *http.Request) (any, error) {
	var q library.ForkRequest
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 8192)).Decode(&q); err != nil {
		return nil, badRequest("卡片参数无效")
	}
	out, err := s.Lib.ForkCard(r.Context(), r.PathValue("id"), q)
	if err == nil {
		s.Bus.Publish("canvas_changed", map[string]string{"canvas_id": out.CanvasID})
	}
	return out, studyError(err)
}
func (s *Server) unifiedSearch(w http.ResponseWriter, r *http.Request) (any, error) {
	q := r.URL.Query()
	limit := 0
	if q.Has("limit") {
		var err error
		limit, err = strconv.Atoi(q.Get("limit"))
		if err != nil {
			return nil, badRequest("无效的结果数量")
		}
	}
	hits, err := s.Lib.UnifiedSearch(r.Context(), q.Get("q"), q.Get("canvas_id"), q.Get("pack_id"), limit)
	return hits, studyError(err)
}

func (s *Server) canvasTrace(w http.ResponseWriter, r *http.Request) (any, error) {
	var event library.CanvasTrace
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4096)).Decode(&event); err != nil {
		return nil, badRequest("阅读事件无效")
	}
	event, err := s.Lib.CheckCanvasTrace(r.Context(), r.PathValue("id"), event)
	if err != nil {
		return nil, studyError(err)
	}
	s.Bus.Publish("canvas_trace", event)
	return event, nil
}
