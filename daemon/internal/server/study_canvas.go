package server

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"github.com/walkerkiller/coursive/daemon/internal/library"
	"io"
	"net/http"
	"os"
	"path"
	"strconv"
	"strings"
)

func studyError(e error) error {
	if errors.Is(e, os.ErrNotExist) || errors.Is(e, sql.ErrNoRows) {
		return apiError{404, "文档不存在"}
	}
	if errors.Is(e, library.ErrStudyConflict) {
		return apiError{409, e.Error()}
	}
	if errors.Is(e, library.ErrStudyLimit) {
		return apiError{413, e.Error()}
	}
	if errors.Is(e, library.ErrStudyInvalid) {
		return badRequest(e.Error())
	}
	return e
}
func (s *Server) createNotebook(w http.ResponseWriter, r *http.Request) (any, error) {
	var q library.Notebook
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 8192)).Decode(&q); err != nil {
		return nil, badRequest("无效的画布标题或课程")
	}
	n, e := s.Lib.CreateNotebook(r.Context(), q.Title, q.CourseID)
	if e == nil {
		s.Bus.Publish("notes_changed", map[string]string{"course_id": n.CourseID, "canvas_id": n.ID})
	}
	return n, studyError(e)
}
func (s *Server) studyCanvas(w http.ResponseWriter, r *http.Request) (any, error) {
	id := r.PathValue("id")
	switch {
	case strings.HasPrefix(r.URL.Path, "/api/notebooks/"):
		id = "nb:" + id
	case strings.HasPrefix(r.URL.Path, "/api/lectures/"):
		id = "lec:" + id
	}
	if r.Method == "GET" {
		d, e := s.Lib.CanvasDocument(r.Context(), id, nil)
		return d, studyError(e)
	}
	var d library.StudyDocument
	b, e := io.ReadAll(http.MaxBytesReader(w, r.Body, library.StudyDocumentLimit))
	if e != nil {
		return nil, apiError{413, "画布超过 32 MiB"}
	}
	if e = json.Unmarshal(b, &d); e != nil {
		return nil, badRequest("画布 JSON 无效")
	}
	d, e = s.Lib.CanvasDocument(r.Context(), id, &d)
	if e != nil {
		return nil, studyError(e)
	}
	s.Bus.Publish("canvas_changed", map[string]any{"canvas_id": id, "revision": d.Revision})
	return d, nil
}
func (s *Server) studyCanvasImport(w http.ResponseWriter, r *http.Request) (any, error) {
	id := r.PathValue("id")
	q := r.URL.Query()
	name := q.Get("name")
	reader := io.Reader(http.MaxBytesReader(w, r.Body, library.StudyAssetLimit+1))
	if rel := q.Get("path"); rel != "" {
		f, e := s.Lib.StudySource(r.Context(), id, rel)
		if e != nil {
			return nil, studyError(e)
		}
		defer f.Close()
		reader = f
		name = path.Base(rel)
	}
	out, e := s.Lib.ImportStudyModule(r.Context(), id, name, reader)
	return out, studyError(e)
}

func (s *Server) studyCanvasContext(w http.ResponseWriter, r *http.Request) (any, error) {
	var q library.StudyContextRequest
	if e := json.NewDecoder(http.MaxBytesReader(w, r.Body, 64<<10)).Decode(&q); e != nil {
		return nil, badRequest("画布上下文请求无效")
	}
	run := s.Lib.StudyContext
	if strings.HasPrefix(r.URL.Path, "/api/canvases/") {
		run = s.Lib.CanvasContext
	}
	out, e := run(r.Context(), r.PathValue("id"), q)
	return out, studyError(e)
}

func (s *Server) studyConversation(w http.ResponseWriter, r *http.Request) (any, error) {
	var next *library.StudyConversation
	if r.Method == "PUT" {
		next = &library.StudyConversation{}
		if e := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4<<20)).Decode(next); e != nil {
			return nil, badRequest("对话数据无效或过大")
		}
	}
	run := s.Lib.StudyConversation
	if strings.HasPrefix(r.URL.Path, "/api/canvases/") {
		run = s.Lib.CanvasConversation
	}
	out, e := run(r.Context(), r.PathValue("id"), r.PathValue("conversation"), next)
	return out, studyError(e)
}
func (s *Server) studyMaterial(w http.ResponseWriter, r *http.Request) (any, error) {
	var q struct {
		Path string `json:"path"`
	}
	if e := json.NewDecoder(http.MaxBytesReader(w, r.Body, 8192)).Decode(&q); e != nil {
		return nil, badRequest("资料引用无效")
	}
	run := s.Lib.ImportStudyMaterial
	if strings.HasPrefix(r.URL.Path, "/api/canvases/") {
		run = s.Lib.ImportCanvasMaterial
	}
	out, e := run(r.Context(), r.PathValue("id"), q.Path)
	return out, studyError(e)
}

func (s *Server) notebookPDFPage(w http.ResponseWriter, r *http.Request) (any, error) {
	return canvasPDFPage(r, s.Lib.NotebookPDFPage)
}
func (s *Server) studyPDFPage(w http.ResponseWriter, r *http.Request) (any, error) {
	return canvasPDFPage(r, s.Lib.StudyPDFPage)
}
func canvasPDFPage(r *http.Request, load func(context.Context, string, string, int) (library.StudyPDFPage, error)) (any, error) {
	page, e := strconv.Atoi(r.URL.Query().Get("page"))
	if e != nil {
		return nil, badRequest("页码无效")
	}
	out, e := load(r.Context(), r.PathValue("id"), r.URL.Query().Get("source"), page)
	return out, studyError(e)
}

// exportPDFPreview renders one page of a PDF the app is about to save.
func (s *Server) exportPDFPreview(w http.ResponseWriter, r *http.Request) (any, error) {
	page, e := strconv.Atoi(r.URL.Query().Get("page"))
	if e != nil {
		return nil, badRequest("页码无效")
	}
	out, e := library.PreviewPDF(r.Context(), http.MaxBytesReader(w, r.Body, library.PDFPreviewLimit+1), page)
	return out, studyError(e)
}

func (s *Server) studyVideoFile(w http.ResponseWriter, r *http.Request) (any, error) {
	s.studyMediaFile(w, r)
	return nil, nil
}

func (s *Server) notebookAsset(w http.ResponseWriter, r *http.Request) (any, error) {
	out, e := s.Lib.ImportNotebookAsset(r.Context(), r.PathValue("id"), r.URL.Query().Get("name"), http.MaxBytesReader(w, r.Body, library.StudyAssetLimit+1), r.URL.Query().Get("paged") == "1")
	return out, studyError(e)
}

func (s *Server) canvasCardNote(_ http.ResponseWriter, r *http.Request) (any, error) {
	var edit *library.CanvasNoteEdit
	if r.Method == http.MethodPut {
		edit = &library.CanvasNoteEdit{}
		if err := decode(r, edit); err != nil {
			return nil, err
		}
	}
	n, err := s.Lib.CanvasCardNote(r.Context(), r.PathValue("id"), r.PathValue("card"), edit)
	if err != nil {
		return nil, studyError(err)
	}
	if edit != nil {
		s.Bus.Publish("notes_changed", map[string]string{"id": n.ID, "lecture_id": n.LectureID, "course_id": n.CourseID})
		s.knowledgeChanged()
	}
	return map[string]string{"id": n.ID, "body": n.Body}, nil
}
