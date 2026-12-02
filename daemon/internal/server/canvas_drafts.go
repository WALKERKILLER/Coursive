package server

import (
	"encoding/json"
	"net/http"

	"github.com/walkerkiller/coursive/daemon/internal/library"
)

func (s *Server) canvasDrafts(w http.ResponseWriter, r *http.Request) (any, error) {
	canvas := r.PathValue("id")
	if r.Method == http.MethodGet {
		drafts, err := s.Lib.ListDrafts(r.Context(), canvas)
		return drafts, studyError(err)
	}
	var result library.CanvasDraft
	var err error
	decoder := json.NewDecoder(http.MaxBytesReader(w, r.Body, 128<<10))
	if id := r.PathValue("draft"); id != "" {
		var q struct {
			IDs []string `json:"reject_op_ids"`
		}
		decoder.DisallowUnknownFields()
		if decoder.Decode(&q) != nil {
			return nil, badRequest("草稿选择无效")
		}
		result, err = s.Lib.RejectDraft(r.Context(), canvas, id, q.IDs)
	} else {
		var d library.CanvasDraft
		if decoder.Decode(&d) != nil {
			return nil, badRequest("草稿无效")
		}
		if isScheduled(r.Context()) {
			d.Author.Kind = "scheduled"
		}
		result, err = s.Lib.CreateDraft(r.Context(), canvas, d)
	}
	if err != nil {
		return nil, studyError(err)
	}
	s.Bus.Publish("canvas_draft_changed", map[string]string{"canvas_id": result.CanvasID, "draft_id": result.ID})
	return result, nil
}

func (s *Server) applyCanvasDraft(w http.ResponseWriter, r *http.Request) (any, error) {
	var q struct {
		IDs []string `json:"accept_op_ids"`
	}
	decoder := json.NewDecoder(http.MaxBytesReader(w, r.Body, 16384))
	decoder.DisallowUnknownFields()
	if decoder.Decode(&q) != nil {
		return nil, badRequest("草稿选择无效")
	}
	out, err := s.Lib.ApplyDraft(r.Context(), r.PathValue("id"), r.PathValue("draft"), q.IDs)
	if err != nil {
		return nil, studyError(err)
	}
	if out.Commit != nil {
		change := map[string]string{"canvas_id": out.Commit.CanvasID, "commit_id": out.Commit.ID, "draft_id": out.Draft.ID}
		s.Bus.Publish("canvas_draft_applied", change)
		s.Bus.Publish("canvas_changed", change)
	}
	return out, nil
}
func (s *Server) canvasCommits(w http.ResponseWriter, r *http.Request) (any, error) {
	canvas := r.PathValue("id")
	if r.Method == http.MethodGet {
		out, err := s.Lib.ListCommits(r.Context(), canvas)
		return out, studyError(err)
	}
	out, err := s.Lib.RevertCommit(r.Context(), canvas, r.PathValue("commit"))
	if err != nil {
		return nil, studyError(err)
	}
	s.Bus.Publish("canvas_changed", map[string]string{"canvas_id": out.Commit.CanvasID, "commit_id": out.Commit.ID})
	return out, nil
}
