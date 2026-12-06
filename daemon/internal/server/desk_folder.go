package server

import (
	"context"
	"encoding/json"
	"github.com/walkerkiller/coursive/daemon/internal/library"
	"net/http"
	"path/filepath"
)

type deskFolderInput struct {
	Request string                 `json:"request_id,omitempty"`
	Canvas  string                 `json:"canvas_id,omitempty"`
	Paths   []string               `json:"paths,omitempty"`
	Subdir  string                 `json:"target_subdir,omitempty"`
	Ops     []library.DeskFolderOp `json:"ops,omitempty"`
}

func (s *Server) deskPrivateRoots() []string {
	return []string{filepath.Dir(s.DeskPairFile), filepath.Join(s.Lib.Root, ".coursive"), filepath.Join(s.Lib.Root, ".desk-actions")}
}
func (s *Server) stageDeskFolder(w http.ResponseWriter, r *http.Request, g appGrant, name string) (any, error) {
	var q deskFolderInput
	if err := deskBody(w, r, &q); err != nil {
		return nil, err
	}
	if g.View == "" || g.Canvas == "" || q.Canvas != "" && q.Canvas != g.Canvas {
		return nil, apiError{403, "请先确认打开目标画布"}
	}
	q.Canvas = g.Canvas
	nonce := q.Request
	q.Request = ""
	if !library.ValidDeskFolderRequest(q.Subdir, q.Ops) {
		return nil, library.ErrStudyInvalid
	}
	var sources []library.DeskImportSource
	if name == "import_materials" {
		if len(q.Ops) != 0 {
			return nil, library.ErrStudyInvalid
		}
		var e error
		sources, e = library.PlanDeskImport(r.Context(), q.Paths, s.deskPrivateRoots())
		if e != nil {
			return nil, e
		}
	} else if len(q.Ops) == 0 || len(q.Paths) > 0 || q.Subdir != "" {
		return nil, library.ErrStudyInvalid
	}
	out, e := s.queueAppAction(g, name, nonce, q)
	if e != nil {
		return nil, e
	}
	a := s.bridge.actions[out.(map[string]string)["request_id"]]
	if a.ImportSources == nil {
		a.ImportSources = sources
	}
	return out, nil
}
func (s *Server) applyDeskFolder(ctx context.Context, a *appAction) error {
	if s.activeDesk().epoch != a.View {
		return apiError{409, "画布已切换，请在目标画布重新提交"}
	}
	var q deskFolderInput
	if e := json.Unmarshal(a.Input, &q); e != nil {
		return e
	}
	receipt, e := s.Lib.ApplyDeskFolder(ctx, q.Canvas, a.ID, q.Subdir, a.ImportSources, q.Ops, s.deskPrivateRoots())
	if e != nil && len(receipt.Changes) == 0 {
		return studyError(e)
	}
	a.Receipt = map[string]any{"canvas_id": q.Canvas, "changes": receipt.Changes, "complete": receipt.Complete}
	if e != nil {
		a.Receipt["reason"] = "部分操作遇到冲突，可以撤销已经完成的操作"
	}
	a.State = "accepted"
	a.Approved = true
	s.notifyDeskFolder(q.Canvas)
	s.publishAction(a)
	return nil
}
func (s *Server) notifyDeskFolder(canvas string) {
	if s.Bus != nil {
		s.Bus.Publish("canvas_folder_changed", map[string]string{"canvas_id": canvas})
	}
}
func (s *Server) undoFolder(ctx context.Context, id string) (any, error) {
	r, e := s.Lib.UndoDeskFolder(ctx, id)
	if e != nil {
		return nil, studyError(e)
	}
	s.notifyDeskFolder(r.Canvas)
	return map[string]any{"undone": true, "changes": r.Changes}, nil
}
