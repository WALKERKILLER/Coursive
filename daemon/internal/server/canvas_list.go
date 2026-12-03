package server

import (
	"encoding/json"
	"net/http"
	"strconv"
	"strings"

	"github.com/walkerkiller/coursive/daemon/internal/library"
)

func queryLimit(r *http.Request) (int, error) {
	q := r.URL.Query()
	if !q.Has("limit") {
		return 0, nil
	}
	n, err := strconv.Atoi(q.Get("limit"))
	if err != nil {
		return 0, badRequest("无效的结果数量")
	}
	return n, nil
}

// canvasChanged also refreshes clients that still list notebooks by notes_changed.
func (s *Server) canvasChanged(id string) {
	s.Bus.Publish("canvas_changed", map[string]string{"canvas_id": id})
	s.Bus.Publish("notes_changed", map[string]string{"canvas_id": id})
}

func (s *Server) listCanvases(w http.ResponseWriter, r *http.Request) (any, error) {
	limit, err := queryLimit(r)
	if err != nil {
		return nil, err
	}
	q := r.URL.Query()
	v, err := s.Lib.ListCanvases(r.Context(), q.Get("pack_id"), q.Get("q"), limit)
	return v, studyError(err)
}

func (s *Server) createCanvas(w http.ResponseWriter, r *http.Request) (any, error) {
	var q struct {
		Title   string   `json:"title"`
		PackIDs []string `json:"pack_ids"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 128<<10)).Decode(&q); err != nil {
		return nil, badRequest("画布参数无效")
	}
	v, err := s.Lib.CreateCanvas(r.Context(), q.Title, q.PackIDs)
	if err == nil {
		s.canvasChanged(v.ID)
	}
	return v, studyError(err)
}

func (s *Server) patchCanvas(w http.ResponseWriter, r *http.Request) (any, error) {
	var p library.CanvasPatch
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 128<<10)).Decode(&p); err != nil {
		return nil, badRequest("画布参数无效")
	}
	v, err := s.Lib.PatchCanvas(r.Context(), r.PathValue("id"), p)
	if err == nil {
		s.canvasChanged(v.ID)
		if p.LastOpenedAt != nil {
			_, raw, _ := strings.Cut(v.ID, ":")
			s.Bus.Publish("canvas_opened", map[string]string{"kind": v.Kind, "id": raw})
		}
	}
	return v, studyError(err)
}

func (s *Server) deleteCanvas(w http.ResponseWriter, r *http.Request) (any, error) {
	id := r.PathValue("id")
	err := s.Lib.DeleteCanvas(r.Context(), id, r.URL.Query().Has("only_empty"))
	if err == nil {
		s.canvasChanged(id)
	}
	return map[string]bool{"ok": err == nil}, studyError(err)
}

func (s *Server) unifiedSearch(w http.ResponseWriter, r *http.Request) (any, error) {
	limit, err := queryLimit(r)
	if err != nil {
		return nil, err
	}
	q := r.URL.Query()
	hits, err := s.Lib.UnifiedSearch(r.Context(), q.Get("q"), q.Get("canvas_id"), q.Get("pack_id"), limit)
	return hits, studyError(err)
}
