package server

import (
	"bytes"
	"context"
	"fmt"
	"io"
	"net/http"
	"path"
	"strings"

	board "github.com/walkerkiller/coursive/daemon/internal/canvas"
)

func (s *Server) deskMaterialPage(ctx context.Context, canvas, rel string, page int) (board.PDFPreview, evidenceRead, error) {
	b, err := s.deskPageOriginal(ctx, canvas, rel)
	if err != nil {
		return board.PDFPreview{}, evidenceRead{}, err
	}
	return s.readDeskPageBytes(ctx, canvas, rel, page, b)
}
func (s *Server) deskPageOriginal(ctx context.Context, canvas, rel string) ([]byte, error) {
	f, e := s.Lib.Boards.OpenFolderMaterial(ctx, canvas, rel)
	if e != nil {
		return nil, e
	}
	defer f.Close()
	b, e := io.ReadAll(io.LimitReader(f, board.PDFPreviewLimit+1))
	if e != nil {
		return nil, e
	}
	if len(b) > board.PDFPreviewLimit {
		return nil, board.ErrStudyLimit
	}
	return b, nil
}
func (s *Server) readDeskPageBytes(ctx context.Context, canvas, rel string, page int, b []byte) (p board.PDFPreview, proof evidenceRead, err error) {
	if page < 1 || page > 5000 {
		return p, proof, board.ErrStudyInvalid
	}

	switch strings.ToLower(path.Ext(rel)) {
	case ".ppt", ".pptx":
		p, err = board.RenderSlidePage(ctx, bytes.NewReader(b), int64(len(b)), page, strings.EqualFold(path.Ext(rel), ".ppt"))
	case ".pdf":
		p, err = s.Lib.Boards.PreviewPDF(ctx, bytes.NewReader(b), page)
	default:
		return p, proof, board.ErrStudyInvalid
	}
	if err != nil {
		return p, proof, err
	}
	_, raw, err := s.Lib.Boards.ResolveCanvas(canvas)
	if err != nil {
		return p, proof, err
	}
	sum := digest(b)
	quote := []rune(p.Text)
	proof = evidenceRead{Tool: "read_material_page", Canvas: canvas, Args: catalogInput{Path: rel, Page: page}, Version: sum, Anchor: board.StudyAnchor{ID: "mcp-" + digest([]byte(fmt.Sprintf("%s|%s|%d|%s", canvas, rel, page, sum)))[:24], WorkspaceID: raw, Kind: "pdf", Page: page, OriginalPath: rel, Fingerprint: sum, Quote: string(quote[:min(len(quote), 160)])}}
	return p, proof, nil
}
func (s *Server) inspectMaterial(w http.ResponseWriter, r *http.Request, g appGrant, name string) (any, error) {
	var q struct {
		Pages  []int  `json:"pages"`
		Path   string `json:"path"`
		Page   int    `json:"page"`
		Offset int    `json:"offset"`
		Limit  int    `json:"limit"`
		Image  bool   `json:"include_image"`
	}
	if err := deskBody(w, r, &q); err != nil {
		return nil, err
	}
	if name == "read_material_pages_batch" {
		if len(q.Pages) == 0 || len(q.Pages) > 8 || q.Image || q.Page != 0 {
			return nil, badRequest("请指定 1 至 8 个不同的页码")
		}
		seen := map[int]bool{}
		for _, n := range q.Pages {
			if n < 1 || n > 5000 || seen[n] {
				return nil, badRequest("页码重复或越界")
			}
			seen[n] = true
		}
	} else if q.Pages != nil {
		return nil, board.ErrStudyInvalid
	}
	if name == "list_material_pages" {
		if q.Offset < 0 || q.Offset > 4999 || q.Limit < 0 || q.Limit > 16 {
			return nil, board.ErrStudyInvalid
		}
		q.Page = q.Offset + 1
		if q.Limit == 0 {
			q.Limit = 8
		}
	}
	s.bridge.mu.Unlock()
	locked := false
	defer func() {
		if !locked {
			s.bridge.mu.Lock()
		}
	}()
	b, err := s.deskPageOriginal(r.Context(), g.Canvas, q.Path)
	if err != nil {
		return nil, err
	}
	if name == "read_material_pages_batch" {
		pages := make([]map[string]any, 0, len(q.Pages))
		proofs := make([]evidenceRead, 0, len(q.Pages))
		for _, n := range q.Pages {
			p, proof, e := s.readDeskPageBytes(r.Context(), g.Canvas, q.Path, n, b)
			if e != nil {
				return nil, e
			}
			pages = append(pages, map[string]any{"page": n, "count": p.Count, "width": p.Width, "height": p.Height, "text": p.Text, "boxes": p.Boxes, "anchor": proof.Anchor, "original_fingerprint": proof.Version})
			proofs = append(proofs, proof)
		}
		s.bridge.mu.Lock()
		locked = true
		if !s.currentWorkspace(r, g) {
			return nil, apiError{401, "画布授权已失效"}
		}
		for i, p := range proofs {
			token, e := s.bridge.proofs.issue(g.Session, g.Task, g.Until, p)
			if e != nil {
				return nil, e
			}
			pages[i]["source_token"] = token
		}
		return map[string]any{"path": q.Path, "pages": pages}, nil
	}
	p, proof, err := s.readDeskPageBytes(r.Context(), g.Canvas, q.Path, q.Page, b)
	if err != nil {
		return nil, err
	}
	out := map[string]any{"path": q.Path, "title": path.Base(q.Path), "page": q.Page, "count": p.Count, "width": p.Width, "height": p.Height, "original_fingerprint": proof.Version}
	if name == "list_material_pages" {
		pages := []map[string]any{}
		for i := q.Page; i <= min(p.Count, q.Page+q.Limit-1); i++ {
			current := p
			if i != q.Page {
				current, _, err = s.readDeskPageBytes(r.Context(), g.Canvas, q.Path, i, b)
				if err != nil {
					return nil, err
				}

			}
			title, _, _ := strings.Cut(strings.TrimSpace(current.Text), "\n")
			label := []rune(title)
			pages = append(pages, map[string]any{"page": i, "width": current.Width, "height": current.Height, "title": string(label[:min(120, len(label))])})
		}
		out["pages"] = pages
		if next := q.Offset + len(pages); next < p.Count {
			out["next_offset"] = next
		}
	}
	s.bridge.mu.Lock()
	locked = true
	if !s.currentWorkspace(r, g) {
		return nil, apiError{401, "画布授权已失效"}
	}
	if name == "read_material_page" {
		token, e := s.bridge.proofs.issue(g.Session, g.Task, g.Until, proof)
		if e != nil {
			return nil, e
		}
		out["source_token"], out["text"], out["boxes"], out["anchor"] = token, p.Text, p.Boxes, proof.Anchor
		if q.Image {
			out["mimeType"], out["data"] = "image/png", p.PNG
		}
	}
	return out, nil
}
