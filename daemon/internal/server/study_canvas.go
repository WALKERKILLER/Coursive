package server

import (
	"database/sql"
	"encoding/json"
	"errors"
	"github.com/walkerkiller/coursive/daemon/internal/library"
	"io"
	"net/http"
	"os"
	"strconv"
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
func (s *Server) studyCanvas(w http.ResponseWriter, r *http.Request) (any, error) {
	id := r.PathValue("id")
	if r.Method == "GET" {
		d, e := s.Lib.CanvasDocument(r.Context(), id, nil)
		if errors.Is(e, library.ErrStudyFormat) {
			return nil, apiError{http.StatusUnprocessableEntity, e.Error()}
		}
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
func (s *Server) canvasRecoveryCopy(w http.ResponseWriter, r *http.Request) (any, error) {
	raw, err := io.ReadAll(http.MaxBytesReader(w, r.Body, library.StudyDocumentLimit))
	if err != nil {
		return nil, apiError{413, "画布超过 32 MiB"}
	}
	return ok(), studyError(s.Lib.SaveCanvasRecoveryCopy(r.Context(), r.PathValue("id"), raw))
}

func (s *Server) studyCanvasContext(w http.ResponseWriter, r *http.Request) (any, error) {
	var q library.StudyContextRequest
	dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, 64<<10))
	dec.DisallowUnknownFields()
	if e := dec.Decode(&q); e != nil {
		return nil, badRequest("画布上下文请求无效")
	}
	out, e := s.Lib.CanvasContext(r.Context(), r.PathValue("id"), q)
	return out, studyError(e)
}

func (s *Server) studyConversation(w http.ResponseWriter, r *http.Request) (any, error) {
	var next *library.StudyConversation
	if r.Method == "PUT" {
		next = &library.StudyConversation{}
		dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4<<20))
		dec.DisallowUnknownFields()
		if e := dec.Decode(next); e != nil {
			return nil, badRequest("对话数据无效或过大")
		}
	}
	out, e := s.Lib.CanvasConversation(r.Context(), r.PathValue("id"), r.PathValue("conversation"), next)
	return out, studyError(e)
}
func (s *Server) studyMaterial(w http.ResponseWriter, r *http.Request) (any, error) {
	id := r.PathValue("id")
	if r.Method == http.MethodGet {
		items, err := s.Lib.CanvasMaterials(r.Context(), id)
		return items, studyError(err)
	}
	var q struct {
		Path string `json:"path"`
	}
	if e := json.NewDecoder(http.MaxBytesReader(w, r.Body, 8192)).Decode(&q); e != nil {
		return nil, badRequest("资料引用无效")
	}
	out, e := s.Lib.ImportCanvasMaterial(r.Context(), id, q.Path)
	return out, studyError(e)
}

func (s *Server) canvasPDFPage(_ http.ResponseWriter, r *http.Request) (any, error) {
	page, e := strconv.Atoi(r.URL.Query().Get("page"))
	if e != nil {
		return nil, badRequest("页码无效")
	}
	out, e := s.Lib.CanvasPDFPage(r.Context(), r.PathValue("id"), r.URL.Query().Get("source"), page)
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
