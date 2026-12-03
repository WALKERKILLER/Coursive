package library

import (
	"bytes"
	"context"
	"encoding/json"
	"encoding/xml"
	"errors"
	"fmt"
	"image/png"
	"io"
	"io/fs"
	"os"
	"os/exec"
	"path"
	"path/filepath"
	"regexp"
	"runtime"
	"sort"
	"strconv"
	"strings"
	"time"
	"unicode/utf16"
)

type StudyTextBox struct {
	Start int     `json:"start"`
	End   int     `json:"end"`
	X     float64 `json:"x"`
	Y     float64 `json:"y"`
	W     float64 `json:"w"`
	H     float64 `json:"h"`
}
type StudyPDFPage struct {
	File   string         `json:"file"`
	Width  int            `json:"width"`
	Height int            `json:"height"`
	Text   string         `json:"text"`
	Count  int            `json:"count"`
	Boxes  []StudyTextBox `json:"boxes"`
}

// stageStudyPDF gives a renderer that cannot inherit descriptors a private
// copy of the already checked input. It never reopens the original by name.
func stageStudyPDF(source io.Reader, output string, limit int64) (string, error) {
	file := filepath.Join(output, "source.pdf")
	dst, err := os.OpenFile(file, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0600)
	if err != nil {
		return "", err
	}
	n, copyErr := io.Copy(dst, io.LimitReader(source, limit+1))
	closeErr := dst.Close()
	if copyErr == nil {
		copyErr = closeErr
	}
	if copyErr == nil && n > limit {
		copyErr = ErrStudyLimit
	}
	if copyErr != nil {
		os.Remove(file)
		return "", copyErr
	}
	return file, nil
}

// Each request renders exactly one page. Images and text have independent bounded outputs.
func renderStudyPage(ctx context.Context, source, output string, page int, files ...*os.File) (StudyPDFPage, error) {
	var out StudyPDFPage
	if len(files) > 0 {
		source = "/dev/fd/3"
	}
	if page < 1 || page > 5000 {
		return out, ErrStudyInvalid
	}
	ctx, cancel := context.WithTimeout(ctx, 45*time.Second)
	defer cancel()
	if runtime.GOOS == "darwin" || runtime.GOOS == "windows" {
		exe, e := os.Executable()
		if e != nil {
			return out, e
		}
		if runtime.GOOS == "windows" {
			// Windows cannot inherit an ExtraFiles descriptor. Stage the validated
			// handle in the existing private render directory.
			if len(files) > 0 {
				source, e = stageStudyPDF(files[0], output, StudyAssetLimit)
				if e != nil {
					return out, e
				}
			}
			_, e = studyPDFCommand(ctx, filepath.Join(filepath.Dir(exe), "pdf-notes", "coursive-pdf-notes.exe"), "study", source, output, strconv.Itoa(page))
		} else {
			_, e = studyPDFCommandFiles(ctx, files, filepath.Join(filepath.Dir(exe), "coursive-study-pdf"), source, output, strconv.Itoa(page))
		}
		if e != nil {
			return out, e
		}
		b, e := os.ReadFile(filepath.Join(output, "page.json"))
		if e != nil {
			return out, e
		}
		if e = json.Unmarshal(b, &out); e != nil {
			return out, e
		}
		if out.File != "page-"+strconv.Itoa(page)+".png" || out.Count < page || out.Count > 5000 ||
			out.Width < 1 || out.Height < 1 || out.Width > 2100000/out.Height ||
			len(out.Text) > 800000 || len(out.Boxes) > 20000 {
			return StudyPDFPage{}, ErrStudyInvalid
		}
		return out, nil
	}
	return renderStudyPopplerPage(ctx, source, output, page, files...)
}

// Poppler reads one page and its word boxes from the same authorized source.
// https://manpages.ubuntu.com/manpages/noble/man1/pdftoppm.1.html
func renderStudyPopplerPage(ctx context.Context, source, output string, page int, files ...*os.File) (StudyPDFPage, error) {
	var out StudyPDFPage
	run := func(ctx context.Context, name string, args ...string) ([]byte, error) {
		return studyPDFCommandFiles(ctx, files, name, args...)
	}
	for _, tool := range []string{"pdfinfo", "pdftoppm", "pdftotext"} {
		if _, e := exec.LookPath(tool); e != nil {
			return out, fmt.Errorf("PDF 组件未安装：请到设置 → 诊断安装 PDF 组件（poppler-utils）")
		}
	}
	info, e := run(ctx, "pdfinfo", source)
	if e != nil {
		return out, e
	}
	m := studyPDFPages.FindSubmatch(info)
	if len(m) != 2 {
		return out, ErrStudyInvalid
	}
	count, _ := strconv.Atoi(string(m[1]))
	if count < 1 || count > 5000 || page < 1 || page > count {
		return out, ErrStudyLimit
	}
	number := strconv.Itoa(page)
	prefix := filepath.Join(output, "page-"+number)
	if _, e = run(ctx, "pdftoppm", "-f", number, "-l", number, "-singlefile", "-scale-to", "1400", "-png", source, prefix); e != nil {
		return out, e
	}
	f, e := os.Open(prefix + ".png")
	if e != nil {
		return out, e
	}
	cfg, e := png.DecodeConfig(io.LimitReader(f, 1<<20))
	f.Close()
	if e != nil {
		return out, e
	}
	raw, e := run(ctx, "pdftotext", "-f", number, "-l", number, "-bbox", "-enc", "UTF-8", source, "-")
	if e != nil {
		return out, e
	}
	var doc struct {
		Body struct {
			Doc struct {
				Pages []struct {
					Width  float64 `xml:"width,attr"`
					Height float64 `xml:"height,attr"`
					Words  []struct {
						X1   float64 `xml:"xMin,attr"`
						Y1   float64 `xml:"yMin,attr"`
						X2   float64 `xml:"xMax,attr"`
						Y2   float64 `xml:"yMax,attr"`
						Text string  `xml:",chardata"`
					} `xml:"word"`
				} `xml:"page"`
			} `xml:"doc"`
		} `xml:"body"`
	}
	if e = xml.Unmarshal(raw, &doc); e != nil {
		return out, e
	}
	out = StudyPDFPage{File: "page-" + number + ".png", Width: cfg.Width, Height: cfg.Height, Count: count, Boxes: []StudyTextBox{}}
	offset := 0
	for _, p := range doc.Body.Doc.Pages {
		if p.Width <= 0 || p.Height <= 0 {
			return out, ErrStudyInvalid
		}
		for _, w := range p.Words {
			if len(out.Boxes) >= 20000 {
				return out, ErrStudyLimit
			}
			if out.Text != "" {
				out.Text += " "
				offset++
			}
			start := offset
			out.Text += w.Text
			offset += len(utf16.Encode([]rune(w.Text)))
			out.Boxes = append(out.Boxes, StudyTextBox{start, offset, w.X1 / p.Width, w.Y1 / p.Height, (w.X2 - w.X1) / p.Width, (w.Y2 - w.Y1) / p.Height})
		}
	}
	return out, nil
}

func (l *Library) CanvasPDFPage(ctx context.Context, id, source string, page int) (StudyPDFPage, error) {
	var out StudyPDFPage
	if page < 1 || page > 5000 || path.Base(source) != "source.pdf" {
		return out, ErrStudyInvalid
	}
	l.studyMu.Lock()
	h, e := l.resolveCanvas(ctx, id)
	l.studyMu.Unlock()
	if e != nil {
		return out, e
	}
	root, canvasDir := h.Root, h.Dir
	defer root.Close()
	if !strings.HasPrefix(source, canvasDir+"/study-assets/") {
		return out, ErrStudyInvalid
	}
	f, e := openStudySource(root, canvasDir, source)
	if e != nil {
		return out, e
	}
	defer f.Close()
	dir := path.Dir(source)
	// The raster is also the saved portable card preview. Rebuildable geometry
	// and text stay in the local cache; old per-asset metadata is still readable.
	cacheDir := canvasDir + "/.coursive/pdf/" + studyHash(source)
	leaf := "page-" + strconv.Itoa(page) + ".json"
	cached := cacheDir + "/" + leaf
	for _, metadata := range []string{cached, dir + "/" + leaf} {
		parent, err := openMaterialDirectory(root, path.Dir(metadata))
		if os.IsNotExist(err) {
			continue
		}
		if err != nil {
			return out, err
		}
		file, err := openPublicMaterial(parent, leaf)
		parent.Close()
		if os.IsNotExist(err) {
			continue
		}
		if err != nil {
			return out, err
		}
		b, err := io.ReadAll(io.LimitReader(file, 2<<20))
		file.Close()
		if err != nil {
			return out, err
		}
		if len(b) < 2<<20 && json.Unmarshal(b, &out) == nil && out.File == dir+"/page-"+strconv.Itoa(page)+".png" {
			if img, err := root.Lstat(out.File); err == nil {
				if !img.Mode().IsRegular() {
					return out, ErrStudyInvalid
				}
				return out, nil
			}
		}
	}
	temp, e := os.MkdirTemp("", "coursive-pdf-page-")
	if e != nil {
		return out, e
	}
	defer os.RemoveAll(temp)
	out, e = renderStudyPage(ctx, "", temp, page, f)
	if e != nil {
		return out, e
	}
	image, e := os.ReadFile(filepath.Join(temp, out.File))
	if e != nil {
		return out, e
	}
	if len(image) > 8<<20 {
		return out, ErrStudyLimit
	}
	out.File = dir + "/" + out.File
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
	if e = writeStudyBytes(root, out.File, image); e != nil {
		return out, e
	}
	b, e := json.Marshal(out)
	if e != nil {
		return out, e
	}
	if e = checkedStudyDir(root, canvasDir, false); e != nil {
		return out, e
	}
	if e = checkedStudyDir(root, cacheDir, true); e != nil {
		return out, e
	}
	e = writeStudyBytes(root, cached, b)
	// Keep the current saved page and at most 32 recent page images in this document's cache.
	entries, _ := fs.ReadDir(root.FS(), dir)
	type cachedPage struct {
		name string
		at   int64
	}
	var candidates []cachedPage
	pinned := map[string]bool{out.File: true}
	if doc, err := h.document(); err == nil {
		for _, o := range doc.Objects {
			pinned[o.Path] = true
		}
	}
	for _, entry := range entries {
		if strings.HasPrefix(entry.Name(), "page-") && strings.HasSuffix(entry.Name(), ".png") && !pinned[dir+"/"+entry.Name()] {
			if info, err := entry.Info(); err == nil {
				candidates = append(candidates, cachedPage{entry.Name(), info.ModTime().UnixNano()})
			}
		}
	}
	sort.Slice(candidates, func(i, j int) bool { return candidates[i].at > candidates[j].at })
	for i := 32; i < len(candidates); i++ {
		root.Remove(dir + "/" + candidates[i].name)
		root.Remove(cacheDir + "/" + strings.TrimSuffix(candidates[i].name, ".png") + ".json")
	}

	return out, e
}

// limitedPDFOutput stops malformed files or tools from allocating unbounded output.
type limitedPDFOutput struct{ bytes.Buffer }

func (w *limitedPDFOutput) Write(p []byte) (int, error) {
	if w.Len()+len(p) > 1<<20 {
		return 0, ErrStudyLimit
	}
	return w.Buffer.Write(p)
}

func studyPDFCommand(ctx context.Context, name string, args ...string) ([]byte, error) {
	return studyPDFCommandFiles(ctx, nil, name, args...)
}
func studyPDFCommandFiles(ctx context.Context, files []*os.File, name string, args ...string) ([]byte, error) {
	cmd := exec.CommandContext(ctx, name, args...)
	cmd.ExtraFiles = files
	cmd.Env = append(os.Environ(), "LC_ALL=C")
	var out limitedPDFOutput
	cmd.Stdout, cmd.Stderr = &out, io.Discard
	if err := cmd.Run(); err != nil {
		var exited *exec.ExitError
		helper := filepath.Base(name)
		missingPDFium := helper == "coursive-pdf-notes.exe" && errors.As(err, &exited) && exited.ExitCode() == 69
		if missingPDFium || errors.Is(err, exec.ErrNotFound) || errors.Is(err, os.ErrNotExist) {
			return nil, fmt.Errorf("PDF 组件不可用：请打开首页「功能准备」或设置 → 诊断检查当前平台的 PDF 组件")
		}
		if ctx.Err() != nil {
			return nil, fmt.Errorf("PDF 处理超时或已取消：%w", ctx.Err())
		}
		// Bundled PDF helpers reserve exit 65 for page limits.
		if (helper == "coursive-study-pdf" || helper == "coursive-pdf-notes.exe") && errors.As(err, &exited) && exited.ExitCode() == 65 {
			return nil, ErrStudyLimit
		}
		// Tool output can contain the document's text or filesystem paths.
		return nil, fmt.Errorf("%w：PDF 处理失败，文件可能损坏、加密或超过限制", ErrStudyInvalid)
	}
	return out.Bytes(), nil
}

var studyPDFPages = regexp.MustCompile(`(?m)^Pages:\s+([0-9]+)\s*$`)
