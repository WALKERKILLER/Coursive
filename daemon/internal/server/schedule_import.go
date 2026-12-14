package server

import (
	"errors"
	"net/http"
	"strings"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/calendar"
	"github.com/walkerkiller/coursive/daemon/internal/library"
	"github.com/walkerkiller/coursive/daemon/internal/lms"
	"github.com/walkerkiller/coursive/daemon/internal/store"
)

func (s *Server) importSchedule(_ http.ResponseWriter, r *http.Request) (any, error) {
	var req struct {
		Kind  string `json:"kind"`
		Space string `json:"spaceId"`
		Data  string `json:"data"`
		Token string `json:"token"`
	}
	if decodeStrict(r.Body, 4<<20, &req) != nil {
		return nil, badRequest("无效的日程导入")
	}
	ctx := r.Context()
	if req.Kind == "lms" {
		if s.LMS == nil {
			return nil, lmsErr(lms.ErrNoSource)
		}
		out, e := s.LMS.ReviewAssignments(ctx, req.Token)
		if e != nil {
			return nil, lmsErr(e)
		}
		if req.Token != "" {
			s.lmsLink(ctx)
			s.scheduleChanged("lms")
			s.Bus.Publish("lms_changed", map[string]string{"what": "synced"})
		}
		return out, nil
	}
	if req.Kind != "ics" {
		return nil, badRequest("请选择日历文件或课程作业")
	}
	course := ""
	if req.Space != library.PersonalSpace {
		if !strings.HasPrefix(req.Space, "course:") {
			return nil, badRequest("未知空间")
		}
		course = strings.TrimPrefix(req.Space, "course:")
		if _, e := s.St.Course(ctx, course); e != nil {
			return nil, badRequest("未找到课程")
		}
	}
	rows, e := calendar.Parse(req.Data, time.Local)
	if e != nil {
		return nil, badRequest(e.Error())
	}
	for i := range rows {
		rows[i].CourseID = course
	}
	out, e := s.Lib.ImportCalendar(ctx, rows, req.Token)
	if errors.Is(e, store.ErrScheduleChanged) {
		return nil, apiError{409, e.Error()}
	}
	if e == nil && req.Token != "" {
		s.scheduleChanged("ics")
	}
	return out, e
}
