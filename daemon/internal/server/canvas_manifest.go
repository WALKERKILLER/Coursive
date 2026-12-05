package server

import (
	"errors"
	"net/http"
	"strconv"
	"strings"

	"github.com/walkerkiller/coursive/daemon/internal/datasync"
	"github.com/walkerkiller/coursive/daemon/internal/library"
)

func (s *Server) canvasManifest(_ http.ResponseWriter, r *http.Request) (any, error) {
	q := r.URL.Query()
	v := library.ManifestViewport{W: 1, H: 1}
	if q.Has("x") || q.Has("y") || q.Has("w") || q.Has("h") {
		for name, field := range map[string]*float64{"x": &v.X, "y": &v.Y, "w": &v.W, "h": &v.H} {
			n, err := strconv.ParseFloat(q.Get(name), 64)
			if err != nil {
				return nil, badRequest("画布视口无效")
			}
			*field = n
		}
	}
	limit := library.DefaultManifestBytes
	if q.Has("max_bytes") {
		n, err := strconv.Atoi(q.Get("max_bytes"))
		if err != nil {
			return nil, badRequest("画布清单上限无效")
		}
		limit = n
	}
	out, err := s.Lib.CanvasManifest(r.Context(), r.PathValue("id"), v, limit)
	return out, studyError(err)
}

func (s *Server) canvasSessions(_ http.ResponseWriter, r *http.Request) (any, error) {
	id := r.PathValue("id")
	canvas, err := s.Lib.CanvasSummaryOf(r.Context(), id)
	if err != nil {
		return nil, studyError(err)
	}
	if r.Method == http.MethodGet {
		ids, err := s.Data.CanvasSessions(id)
		return map[string]any{"sessions": ids}, dataErr(err)
	}
	session := r.PathValue("session")
	if session == "" || len(session) > 100 || strings.ContainsAny(session, "/\\:\x00\r\n") {
		return nil, badRequest("会话标识无效")
	}
	course := ""
	if len(canvas.PackIDs) > 0 {
		course = canvas.PackIDs[0]
	}
	err = s.Data.BindCanvasSession(r.Context(), id, course, session)
	if errors.Is(err, datasync.ErrSessionOwner) {
		return nil, apiError{409, err.Error()}
	}
	return ok(), dataErr(err)
}
