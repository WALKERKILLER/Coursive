package server

import (
	"context"
	"encoding/json"
	"fmt"

	"github.com/walkerkiller/coursive/daemon/internal/store"
)

type coursePortableState struct {
	User     store.UserState     `json:"user"`
	Activity []store.ActivityRow `json:"activity"`
}

// LearningState is the portable projection for one entire library.
func (s *Server) LearningState(ctx context.Context) ([]byte, error) {
	user, err := s.St.ExportUserState(ctx)
	if err != nil {
		return nil, err
	}
	activity, err := s.St.ActivityRows(ctx)
	if err != nil {
		return nil, err
	}
	return json.Marshal(coursePortableState{user, activity})
}

func (s *Server) MergeLearningState(ctx context.Context, b []byte) (bool, error) {
	var state coursePortableState
	if err := json.Unmarshal(b, &state); err != nil {
		return false, err
	}
	// Validate cross-references before applying any bookmark or activity row.
	owners := map[string]string{}
	for _, row := range state.Activity {
		if row.LectureID == "" {
			continue
		}
		owner, known := owners[row.LectureID]
		if !known {
			lecture, err := s.St.Lecture(ctx, row.LectureID)
			if err != nil {
				return false, err
			}
			owner = lecture.CourseID
			owners[row.LectureID] = owner
		}
		if owner != row.CourseID {
			return false, fmt.Errorf("同步学习记录的课次不属于对应课程：%s", row.LectureID)
		}
	}
	changed, err := s.St.MergeLearningState(ctx, state.User, state.Activity)
	if changed && err == nil {
		s.homeStateChanged()
		s.Bus.Publish("lecture_changed", map[string]string{"reason": "sync"})
		s.Bus.Publish("activity_changed", map[string]string{"reason": "sync"})
	}
	return changed, err
}
