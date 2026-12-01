package server

import (
	"encoding/json"
	"net/http"
	"strconv"

	"github.com/walkerkiller/coursive/daemon/internal/library"
)

func (s *Server) listCanvases(w http.ResponseWriter, r *http.Request) (any, error) {
	q := r.URL.Query()
	limit := 0
	if q.Has("limit") {
		var err error
		limit, err = strconv.Atoi(q.Get("limit"))
		if err != nil {
			return nil, badRequest("画布数量无效")
		}
	}
	v, err := s.Lib.ListCanvases(r.Context(), q.Get("pack_id"), q.Get("q"), limit)
	return v, studyError(err)
}
func (s *Server) createCanvas(w http.ResponseWriter, r *http.Request) (any, error) {
	var q struct {
		Title        string   `json:"title"`
		PackIDs      []string `json:"pack_ids"`
		LectureID    string   `json:"lecture_id"`
		InitialFiles []string `json:"initial_files"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 128<<10)).Decode(&q); err != nil {
		return nil, badRequest("画布参数无效")
	}
	v, err := s.Lib.CreateCanvas(r.Context(), q.Title, q.PackIDs, q.LectureID, q.InitialFiles...)
	if err == nil {
		s.Bus.Publish("canvas_changed", map[string]string{"canvas_id": v.ID})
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
		s.Bus.Publish("canvas_changed", map[string]string{"canvas_id": v.ID})
	}
	return v, studyError(err)
}
func (s *Server) deleteCanvas(w http.ResponseWriter, r *http.Request) (any, error) {
	id := r.PathValue("id")
	var err error
	if r.URL.Query().Has("only_empty") {
		err = s.Lib.DiscardEmptyCanvas(r.Context(), id)
	} else {
		err = s.Lib.DeleteCanvas(r.Context(), id)
	}
	if err == nil {
		s.Bus.Publish("canvas_changed", map[string]string{"canvas_id": id})
	}
	return map[string]bool{"ok": err == nil}, studyError(err)
}
func (s *Server) canvasViewport(w http.ResponseWriter, r *http.Request) (any, error) {
	var next *library.CanvasViewport
	if r.Method == http.MethodPut {
		next = &library.CanvasViewport{}
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 128<<10)).Decode(next); err != nil {
			return nil, badRequest("视口数据无效")
		}
	}
	v, err := s.Lib.CanvasViewport(r.Context(), r.PathValue("id"), next)
	return v, studyError(err)
}

func (s *Server) canvasAsset(w http.ResponseWriter, r *http.Request) (any, error) {
	id := r.PathValue("id")
	q := r.URL.Query()
	if rel := q.Get("path"); rel != "" {
		v, err := s.Lib.ImportCanvasMaterial(r.Context(), id, rel)
		return v, studyError(err)
	}
	out, err := s.Lib.ImportCanvasAsset(r.Context(), id, q.Get("name"), http.MaxBytesReader(w, r.Body, library.StudyAssetLimit+1), q.Get("paged") != "0")
	return out, studyError(err)
}

func (s *Server) attachCanvasMaterial(w http.ResponseWriter, r *http.Request) (any, error) {
	var q struct {
		Lecture string `json:"lecture_id"`
		Pack    string `json:"pack_id"`
		Path    string `json:"path"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 8192)).Decode(&q); err != nil {
		return nil, badRequest("资料参数无效")
	}
	var v library.CanvasSummary
	var err error
	if q.Lecture != "" && q.Path != "" {
		return nil, badRequest("请选择一项资料")
	}
	if q.Lecture != "" {
		v, err = s.Lib.AttachLecture(r.Context(), r.PathValue("id"), q.Pack, q.Lecture)
	} else {
		v, err = s.Lib.AttachCanvasMaterial(r.Context(), r.PathValue("id"), q.Pack, q.Path)
	}
	if err == nil {
		s.Bus.Publish("canvas_changed", map[string]string{"canvas_id": v.ID})
	}
	return v, studyError(err)
}
