package server

import (
	"encoding/json"
	"io"
	"net/http"

	"github.com/walkerkiller/coursive/daemon/internal/library"
)

func (s *Server) courseReviewDrafts(w http.ResponseWriter, r *http.Request) (any, error) {
	course := r.PathValue("id")
	if r.Method == http.MethodGet {
		target, err := s.Lib.CourseReviewTarget(r.Context(), course)
		return map[string]string{"canvas_id": target}, studyError(err)
	}

	var q library.CourseReviewRequest
	decoder := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4096))
	decoder.DisallowUnknownFields()
	if decoder.Decode(&q) != nil || decoder.Decode(new(any)) != io.EOF {
		return nil, badRequest("课程复习建议无效")
	}
	if s.Data == nil {
		return nil, apiError{http.StatusForbidden, "课程复习未启用"}
	}
	var receipt library.CourseReviewReceipt
	var created bool
	allowed, err := s.Data.WithCourseReview(r.Context(), q.SessionID, course, func() error {
		var err error
		receipt, created, err = s.Lib.StageCourseReview(r.Context(), course, q)
		return err
	})
	if err != nil {
		return nil, studyError(err)
	}
	if !allowed {
		return nil, apiError{http.StatusForbidden, "课程复习未启用"}
	}
	if created {
		s.Bus.Publish("canvas_draft_changed", map[string]string{"canvas_id": receipt.CanvasID, "draft_id": receipt.DraftID})
		s.Data.Soon(s.Ctx)
	}
	return receipt, nil
}
