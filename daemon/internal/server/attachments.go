package server

import (
	"encoding/json"
	"github.com/walkerkiller/coursive/daemon/internal/library"
	"net/http"
)

func (s *Server) attach(_ http.ResponseWriter, r *http.Request) (any, error) {
	if s.Data == nil {
		return nil, apiError{503, "附件存储不可用"}
	}
	q := r.URL.Query()
	ref, err := s.Lib.Attach(r.Context(), s.Data.Roots.Data, q.Get("canvas"), q.Get("name"), r.Body)
	return ref, materialError(err)
}
func (s *Server) attachment(w http.ResponseWriter, r *http.Request) (any, error) {
	if s.Data == nil {
		return nil, apiError{503, "附件存储不可用"}
	}
	roots := s.Data.Roots
	if r.Method == "GET" {
		return roots.AttachmentDraft(r.URL.Query().Get("thread"), nil)
	}
	var req struct {
		Ref     library.AttachmentRef   `json:"ref"`
		Files   []library.AttachmentRef `json:"files"`
		Target  string                  `json:"target"`
		Path    string                  `json:"path"`
		Page    int                     `json:"page"`
		Editing bool                    `json:"editing"`
	}
	if decodeStrict(r.Body, 65536, &req) != nil {
		return nil, badRequest("附件信息无效")
	}
	ctx := r.Context()
	switch r.PathValue("action") {
	case "draft":
		if len(req.Files) > 12 {
			return nil, badRequest("附件过多")
		}
		b, _ := json.Marshal(req.Files)
		return roots.AttachmentDraft(req.Target, b)
	case "reference":
		v, e := s.Lib.ReferenceMaterial(ctx, req.Target, req.Path)
		return v, materialError(e)
	case "save":
		v, e := s.Lib.PromoteMaterial(ctx, roots.Data, req.Ref, req.Target)
		if e == nil {
			s.Bus.Publish("canvas_folder_changed", map[string]string{"canvas_id": req.Target})
		}
		return v, materialError(e)
	case "place":
		v, e := s.Lib.PromoteCanvas(ctx, roots.Data, req.Ref, req.Target, req.Editing)
		return v, materialError(e)
	case "preview", "file":
		f, e := s.Lib.OpenAttachment(ctx, roots.Data, req.Ref)
		if e != nil {
			return nil, materialError(e)
		}
		defer f.Close()
		if r.PathValue("action") == "file" {
			s.serveMaterialFile(w, r, f, req.Ref.Name)
			return nil, nil
		}
		v, b, e := s.Lib.AttachmentPage(ctx, f, req.Page)
		return map[string]any{"page": v, "image": b}, materialError(e)
	}
	return nil, badRequest("附件操作无效")
}
