package server

import (
	"errors"
	"mime"
	"net/http"
	"os"
	"path"
	"strconv"

	"github.com/walkerkiller/coursive/daemon/internal/library"
)

// Keep operating-system paths private. Clients only need a status and a
// message for the relative path they selected in the materials browser.
func materialError(err error) error {
	if err == nil {
		return nil
	}
	if e := studyError(err); e != err {
		return e
	}
	if errors.Is(err, os.ErrPermission) {
		return apiError{403, "无法访问所选文件"}
	}
	return apiError{500, "无法完成素材文件操作"}
}

func (s *Server) canvasFolder(w http.ResponseWriter, r *http.Request) (any, error) {
	id := r.PathValue("id")
	if r.Method == http.MethodGet {
		if r.URL.Query().Get("path") == "" {
			if err := s.Lib.RefreshCourseMaterials(r.Context(), id); err != nil {
				return nil, materialError(err)
			}
		}
		var out library.CanvasFolderListing
		var err error
		if term := r.URL.Query().Get("q"); term != "" {
			out, err = s.Lib.SearchCanvasFolder(r.Context(), id, r.URL.Query().Get("path"), term)
		} else {
			out, err = s.Lib.CanvasFolder(r.Context(), id, r.URL.Query().Get("path"))
		}
		return out, materialError(err)
	}
	var req struct {
		Path string `json:"path"`
		To   string `json:"to"`
	}
	if err := decodeStrict(r.Body, 16<<10, &req); err != nil {
		return nil, badRequest("无效的文件夹操作")
	}
	var out library.CanvasFolderItem
	var err error
	if r.Method == http.MethodPatch {
		out, err = s.Lib.MoveFolderMaterial(r.Context(), id, req.Path, req.To)
	} else {
		out, err = s.Lib.CreateMaterialDirectory(r.Context(), id, req.Path)
	}
	if err == nil {
		s.Bus.Publish("canvas_folder_changed", map[string]string{"canvas_id": id})
	}
	return out, materialError(err)
}

func (s *Server) canvasFolderFile(w http.ResponseWriter, r *http.Request) (any, error) {
	id, rel := r.PathValue("id"), r.URL.Query().Get("path")
	if r.Method == http.MethodPost {
		out, err := s.Lib.UploadFolderMaterial(r.Context(), id, rel, r.Body)
		if err == nil {
			s.Bus.Publish("canvas_folder_changed", map[string]string{"canvas_id": id})
		}
		return out, materialError(err)
	}
	file, err := s.Lib.OpenFolderMaterial(r.Context(), id, rel)
	if err != nil {
		return nil, materialError(err)
	}
	defer file.Close()
	s.serveMaterialFile(w, r, file, path.Base(rel))
	return nil, nil
}

func (s *Server) serveMaterialFile(w http.ResponseWriter, r *http.Request, file *os.File, name string) {
	info, err := file.Stat()
	if err != nil {
		http.NotFound(w, r)
		return
	}
	w.Header().Set("Content-Type", "application/octet-stream")
	w.Header().Set("Content-Disposition", mime.FormatMediaType("attachment", map[string]string{"filename": name}))
	w.Header().Set("X-Content-Type-Options", "nosniff")
	http.ServeContent(w, r, name, info.ModTime(), file)
}

func (s *Server) placeFolderMaterial(_ http.ResponseWriter, r *http.Request) (any, error) {
	var req struct {
		Path string `json:"path"`
	}
	if err := decodeStrict(r.Body, 8192, &req); err != nil {
		return nil, badRequest("无效的素材路径")
	}
	out, err := s.Lib.PlaceFolderMaterial(r.Context(), r.PathValue("id"), req.Path)
	return out, materialError(err)
}

func (s *Server) parseFolderPDF(_ http.ResponseWriter, r *http.Request) (any, error) {
	var req struct {
		Path string `json:"path"`
	}
	if err := decodeStrict(r.Body, 8192, &req); err != nil {
		return nil, badRequest("无效的素材路径")
	}
	if s.MinerU == nil {
		return nil, apiError{503, "课件解析不可用"}
	}
	if s.Bus != nil {
		s.Bus.Publish("material_parse", map[string]bool{"running": true})
		defer s.Bus.Publish("material_parse", map[string]bool{"running": false})
	}
	info, err := s.Lib.PrepareFolderPDF(r.Context(), r.PathValue("id"), req.Path, s.MinerU)
	return info, materialError(err)
}

func (s *Server) materialPassage(_ http.ResponseWriter, r *http.Request) (any, error) {
	q := r.URL.Query()
	offset, limit := 0, 2000
	var err error
	if q.Has("offset") {
		offset, err = strconv.Atoi(q.Get("offset"))
		if err != nil {
			return nil, badRequest("资料位置无效")
		}
	}
	if q.Has("limit") {
		limit, err = strconv.Atoi(q.Get("limit"))
		if err != nil {
			return nil, badRequest("资料范围无效")
		}
	}
	var parser library.MaterialParser
	if s.MinerU != nil {
		parser = s.MinerU
	}
	var out library.MaterialPassage
	if q.Has("fingerprint") {
		out, err = s.Lib.VerifyMaterialPassage(r.Context(), r.PathValue("id"), q.Get("path"), offset, limit, parser, q.Get("fingerprint"))
	} else {
		out, err = s.Lib.MaterialPassage(r.Context(), r.PathValue("id"), q.Get("path"), offset, limit, parser)
	}
	if errors.Is(err, library.ErrMaterialEvidenceStale) {
		return nil, apiError{http.StatusPreconditionFailed, err.Error()}
	}
	if errors.Is(err, library.ErrCoursewareUnparsed) {
		return nil, apiError{409, "请先在素材目录解析 PDF"}
	}
	return out, materialError(err)
}

func (s *Server) courseCanvasItems(_ http.ResponseWriter, r *http.Request) (any, error) {
	var req library.CourseCanvasItems
	if err := decodeStrict(r.Body, 128<<10, &req); err != nil {
		return nil, badRequest("无效的课程资料")
	}
	id := r.PathValue("id")
	cards, err := s.Lib.PlaceCourseItems(r.Context(), id, req)
	if err != nil {
		return nil, materialError(err)
	}
	s.canvasChanged(id)
	return map[string]any{"canvas_id": id, "card_ids": cards}, nil
}
