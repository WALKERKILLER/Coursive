package server

import (
	"bytes"
	"context"
	"fmt"
	"image"
	"image/draw"
	"image/png"
	"io"
	"math"
	"net/http"
	"path"
	"strings"
	"unicode/utf16"

	"github.com/walkerkiller/coursive/daemon/internal/library"
	"github.com/walkerkiller/coursive/daemon/internal/office"
	xdraw "golang.org/x/image/draw"
)

func (s *Server) deskMaterialPage(ctx context.Context, canvas, rel string, page int) (library.PDFPreview, evidenceRead, error) {
	b, err := s.deskPageOriginal(ctx, canvas, rel)
	if err != nil {
		return library.PDFPreview{}, evidenceRead{}, err
	}
	return s.readDeskPageBytes(ctx, canvas, rel, page, b)
}
func (s *Server) deskPageOriginal(ctx context.Context, canvas, rel string) ([]byte, error) {
	f, e := s.Lib.OpenFolderMaterial(ctx, canvas, rel)
	if e != nil {
		return nil, e
	}
	defer f.Close()
	b, e := io.ReadAll(io.LimitReader(f, library.PDFPreviewLimit+1))
	if e != nil {
		return nil, e
	}
	if len(b) > library.PDFPreviewLimit {
		return nil, library.ErrStudyLimit
	}
	return b, nil
}
func (s *Server) readDeskPageBytes(ctx context.Context, canvas, rel string, page int, b []byte) (p library.PDFPreview, proof evidenceRead, err error) {
	if page < 1 || page > 5000 {
		return p, proof, library.ErrStudyInvalid
	}

	switch strings.ToLower(path.Ext(rel)) {
	case ".ppt", ".pptx":
		p, err = deskSlidePage(ctx, b, page, strings.EqualFold(path.Ext(rel), ".ppt"))
	case ".pdf":
		p, err = s.Lib.PreviewPDF(ctx, bytes.NewReader(b), page)
	default:
		return p, proof, library.ErrStudyInvalid
	}
	if err != nil {
		return p, proof, err
	}
	_, raw, err := library.SplitCanvasID(canvas)
	if err != nil {
		return p, proof, err
	}
	sum := digest(b)
	quote := []rune(p.Text)
	proof = evidenceRead{Tool: "read_material_page", Canvas: canvas, Args: catalogInput{Path: rel, Page: page}, Version: sum, Anchor: library.StudyAnchor{ID: "mcp-" + digest([]byte(fmt.Sprintf("%s|%s|%d|%s", canvas, rel, page, sum)))[:24], WorkspaceID: raw, Kind: "pdf", Page: page, OriginalPath: rel, Fingerprint: sum, Quote: string(quote[:min(len(quote), 160)])}}
	return p, proof, nil
}
func (s *Server) inspectMaterial(w http.ResponseWriter, r *http.Request, g appGrant, name string) (any, error) {
	var q struct {
		Path   string `json:"path"`
		Page   int    `json:"page"`
		Offset int    `json:"offset"`
		Limit  int    `json:"limit"`
		Image  bool   `json:"include_image"`
	}
	if err := deskBody(w, r, &q); err != nil {
		return nil, err
	}
	if name == "list_material_pages" {
		if q.Offset < 0 || q.Offset > 4999 || q.Limit < 0 || q.Limit > 16 {
			return nil, library.ErrStudyInvalid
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

func deskSlidePage(ctx context.Context, raw []byte, page int, binary bool) (library.PDFPreview, error) {
	var out library.PDFPreview
	read := office.ReadSlidePage
	if binary {
		read = office.ReadBinarySlidePage
	}
	s, e := read(ctx, raw, page)
	if e != nil {
		return out, library.ErrStudyInvalid
	}
	scale := 1280 / max(s.Width, s.Height)
	out.Page, out.Count, out.Width, out.Height = page, s.Count, max(1, int(math.Round(s.Width*scale))), max(1, int(math.Round(s.Height*scale)))
	im := image.NewRGBA(image.Rect(0, 0, out.Width, out.Height))
	draw.Draw(im, im.Bounds(), image.White, image.Point{}, draw.Src)
	var text strings.Builder
	end := 0
	for _, shape := range s.Shapes {
		x, y := max(0, min(1, shape.X)), max(0, min(1, shape.Y))
		right, bottom := max(x, min(1, shape.X+shape.W)), max(y, min(1, shape.Y+shape.H))
		area := image.Rect(int(x*float64(out.Width)), int(y*float64(out.Height)), int(right*float64(out.Width)), int(bottom*float64(out.Height)))
		if len(shape.Image) > 0 && !area.Empty() {
			cfg, _, e := image.DecodeConfig(bytes.NewReader(shape.Image))
			if e == nil && cfg.Width > 0 && cfg.Height > 0 && int64(cfg.Width)*int64(cfg.Height) <= 16<<20 {
				img, _, e := image.Decode(bytes.NewReader(shape.Image))
				if e == nil {
					xdraw.ApproxBiLinear.Scale(im, area, img, img.Bounds(), draw.Over, nil)
				}
			}
		}
		if shape.Text != "" {
			if text.Len()+len(shape.Text) > 800000 {
				return out, library.ErrStudyLimit
			}
			if text.Len() > 0 {
				text.WriteByte('\n')
				end++
			}
			start := end
			end += len(utf16.Encode([]rune(shape.Text)))
			text.WriteString(shape.Text)
			if !area.Empty() {
				out.Boxes = append(out.Boxes, library.StudyTextBox{Start: start, End: end, X: x, Y: y, W: right - x, H: bottom - y})
				drawDeskText(im, area, shape.Text, min(36, max(12, float64(area.Dy())/4)))
			}
		}
	}
	out.Text = text.String()
	var buf bytes.Buffer
	if e = png.Encode(&buf, im); e != nil {
		return out, e
	}
	out.PNG = buf.Bytes()
	return out, nil
}
