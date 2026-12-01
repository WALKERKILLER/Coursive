package server

import (
	"github.com/walkerkiller/coursive/daemon/internal/portable"
	"io"
	"net/http"
	"os"
)

func (s *Server) canvasBundle(w http.ResponseWriter, r *http.Request) (any, error) {
	tmp, err := os.CreateTemp("", "coursive-bundle-*.zip")
	if err != nil {
		return nil, err
	}
	defer os.Remove(tmp.Name())
	defer tmp.Close()
	if r.Method == "GET" {
		err = s.Lib.ExportCanvasBundle(r.Context(), r.PathValue("id"), r.URL.Query().Get("media") == "1", tmp)
		if err != nil {
			return nil, studyError(err)
		}
		if _, err = tmp.Seek(0, io.SeekStart); err != nil {
			return nil, err
		}
		w.Header().Set("Content-Type", "application/vnd.coursive.canvas+zip")
		w.Header().Set("Content-Disposition", `attachment; filename="canvas.coursive"`)
		_, err = io.Copy(w, tmp)
		return nil, err
	}
	n, err := io.Copy(tmp, http.MaxBytesReader(w, r.Body, portable.CanvasBundleLimit))
	if err != nil {
		return nil, badRequest("画布包超过限制或传输中断")
	}
	out, err := s.Lib.ImportCanvasBundle(r.Context(), tmp, n)
	if err != nil {
		return nil, studyError(err)
	}
	s.Bus.Publish("canvas_changed", map[string]string{"canvas_id": out.ID})
	return out, nil
}
