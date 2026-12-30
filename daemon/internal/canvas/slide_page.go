package canvas

import (
	"bytes"
	"context"
	"image"
	"image/color"
	"image/draw"
	"image/png"
	"io"
	"math"
	"os"
	"path"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"unicode/utf16"

	"github.com/walkerkiller/coursive/daemon/internal/office"
	"github.com/walkerkiller/coursive/daemon/internal/vault"
	xdraw "golang.org/x/image/draw"
	"golang.org/x/image/font"
	"golang.org/x/image/font/basicfont"
	"golang.org/x/image/font/opentype"
	"golang.org/x/image/math/fixed"
)

func isSlides(name string) bool {
	ext := strings.ToLower(path.Ext(name))
	return ext == ".ppt" || ext == ".pptx"
}

// PagedDocument reports whether cards show the file page by page.
func PagedDocument(name string) bool {
	return isSlides(name) || strings.EqualFold(path.Ext(name), ".pdf")
}

// renderDocumentPage renders one page of the checked original f into output.
func (l *Service) renderDocumentPage(ctx context.Context, name, output string, page int, f *os.File) (StudyPDFPage, error) {
	if !isSlides(name) {
		return l.renderPage(ctx, "", output, page, f)
	}
	var out StudyPDFPage
	st, err := f.Stat()
	if err != nil {
		return out, err
	}
	p, err := RenderSlidePage(ctx, f, st.Size(), page, strings.EqualFold(path.Ext(name), ".ppt"))
	if err != nil {
		return out, err
	}
	out = StudyPDFPage{File: "page-" + strconv.Itoa(page) + ".png", Width: p.Width, Height: p.Height, Text: p.Text, Count: p.Count, Boxes: p.Boxes}
	out.NormalizeBoxes()
	return out, vault.WriteInput(output, out.File, p.PNG)
}

// slideCard turns card into a paged document when its first slide can be drawn.
// Otherwise the caller keeps the text it extracted.
func (l *Service) slideCard(ctx context.Context, card *StudyObject, name string, f *os.File) bool {
	if !isSlides(name) {
		return false
	}
	temp, err := os.MkdirTemp("", "coursive-slides-")
	if err != nil {
		return false
	}
	defer os.RemoveAll(temp)
	page, err := l.renderDocumentPage(ctx, name, temp, 1, f)
	if err != nil {
		return false
	}
	card.show(page)
	return true
}

// show fills a paged card with its first page. The image is rendered on demand.
func (o *StudyObject) show(page StudyPDFPage) {
	o.Type, o.Path, o.Text = "pdfdoc", "", page.Text
	o.Page, o.PageCount, o.TextBoxes = 1, page.Count, page.Boxes
	o.PageAspect = float64(page.Width) / float64(page.Height)
	o.W, o.H = 600, 600/o.PageAspect+86
}

// RenderSlidePage draws the text and pictures of one slide at their positions.
// Shapes, charts, tables and themes are left out.
func RenderSlidePage(ctx context.Context, file io.ReaderAt, size int64, page int, binary bool) (PDFPreview, error) {
	var out PDFPreview
	read := office.ReadSlidePage
	if binary {
		read = office.ReadBinarySlidePage
	}
	s, e := read(ctx, file, size, page)
	if e != nil {
		return out, ErrStudyInvalid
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
				return out, ErrStudyLimit
			}
			if text.Len() > 0 {
				text.WriteByte('\n')
				end++
			}
			start := end
			end += len(utf16.Encode([]rune(shape.Text)))
			text.WriteString(shape.Text)
			if !area.Empty() {
				out.Boxes = append(out.Boxes, StudyTextBox{Start: start, End: end, X: x, Y: y, W: right - x, H: bottom - y})
				DrawText(im, area, shape.Text, min(36, max(12, float64(area.Dy())/4)))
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

// The first readable system font with Chinese glyphs.
var textFont = sync.OnceValue(func() *opentype.Font {
	for _, file := range []string{
		"/System/Library/Fonts/PingFang.ttc",
		"/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc",
		"/usr/share/fonts/noto-cjk/NotoSansCJK-Regular.ttc",
		"/system/fonts/NotoSansCJK-Regular.ttc",
		"/system/fonts/HarmonyOS_Sans_SC.ttf",
		"C:/Windows/Fonts/msyh.ttc",
	} {
		b, e := os.ReadFile(filepath.FromSlash(file))
		if e != nil {
			continue
		}
		collection, e := opentype.ParseCollection(b)
		if e != nil {
			continue
		}
		f, e := collection.Font(0)
		if e == nil {
			return f
		}
	}
	return nil
})

func textFace(size float64) font.Face {
	if f := textFont(); f != nil {
		face, e := opentype.NewFace(f, &opentype.FaceOptions{Size: size, DPI: 72})
		if e == nil {
			return face
		}
	}
	return basicfont.Face7x13
}

// DrawText wraps body inside area and drops the lines that do not fit.
func DrawText(dst *image.RGBA, area image.Rectangle, body string, size float64) {
	if area.Empty() {
		return
	}
	face := textFace(size)
	defer face.Close()
	d := font.Drawer{Dst: dst.SubImage(area).(*image.RGBA), Src: image.NewUniform(color.RGBA{30, 34, 38, 255}), Face: face}
	step := face.Metrics().Height.Ceil() + 2
	x, y := area.Min.X, area.Min.Y+face.Metrics().Ascent.Ceil()
	var line strings.Builder
	flush := func() {
		d.Dot = fixed.P(area.Min.X, y)
		d.DrawString(line.String())
		line.Reset()
		y += step
		x = area.Min.X
	}
	for _, v := range body {
		if v == '\n' {
			flush()
			if y > area.Max.Y {
				break
			}
			continue
		}
		adv, _ := face.GlyphAdvance(v)
		if x+adv.Ceil() > area.Max.X && line.Len() > 0 {
			flush()
		}
		if y > area.Max.Y {
			break
		}
		line.WriteRune(v)
		x += adv.Ceil()
	}
	if y <= area.Max.Y {
		flush()
	}
}
