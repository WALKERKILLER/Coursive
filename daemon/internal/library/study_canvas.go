package library

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path"
	"path/filepath"
	"strings"
	"unicode/utf8"

	"github.com/walkerkiller/coursive/daemon/internal/canvas"
	"github.com/walkerkiller/coursive/daemon/internal/canvasfiles"
	"github.com/walkerkiller/coursive/daemon/internal/spaces"
	"github.com/walkerkiller/coursive/daemon/internal/vault"
	"github.com/walkerkiller/coursive/daemon/internal/vault/filecommit"
)

func (l *Library) studyRoot(ctx context.Context, id string) (*os.Root, string, error) {
	if canvas.IsStandalone(ctx, id) {
		return l.notebookRoot(id)
	}
	g := l.Native.Snapshot()
	b, ok := g.Lecture(id)
	if !ok {
		if _, _, _, e := l.EnsureLecture(ctx, id); e != nil {
			return nil, "", e
		}
		g = l.Native.Snapshot()
		b, ok = g.Lecture(id)
		if !ok {
			return nil, "", os.ErrNotExist
		}
	}
	return l.boardRoot(b)
}

func (l *Library) boardRoot(b spaces.Canvas) (*os.Root, string, error) {
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return nil, "", err
	}
	dir := b.Dir(l.Native.Snapshot().Spaces[b.SpaceID])
	if err = canvas.CheckedStudyDir(root, dir, false); err != nil {
		root.Close()
		return nil, "", err
	}
	return root, dir, nil
}

func (l *Library) StudyCanvas(ctx context.Context, id string) (StudyDocument, error) {
	if canvas.IsStandalone(ctx, id) {
		return l.NotebookCanvas(ctx, id, nil)
	}
	defer l.entities.Acquire(l.boardKey(id))()
	r, dir, e := l.studyRoot(ctx, id)
	if e != nil {
		return StudyDocument{}, e
	}
	defer r.Close()
	return canvas.ReadStudy(r, dir)
}

func (l *Library) SaveStudyCanvas(ctx context.Context, id string, d StudyDocument) (StudyDocument, error) {
	defer l.entities.Acquire(l.boardKey(id))()
	r, dir, e := l.studyRoot(ctx, id)
	if e != nil {
		return d, e
	}
	defer r.Close()
	return l.saveStudy(ctx, r, dir, id, d)
}

func (l *Library) saveStudy(ctx context.Context, r *os.Root, dir, id string, d StudyDocument) (StudyDocument, error) {
	return l.saveStudyDecision(ctx, r, dir, id, d, nil)
}

func (l *Library) saveStudyDecision(ctx context.Context, r *os.Root, dir, id string, d StudyDocument, decision *DeskDecision, patches ...canvasfiles.DeskPatch) (StudyDocument, error) {
	var boardMeta spaces.Canvas
	if e := spaces.Read(r, dir+"/canvas.json", &boardMeta); e != nil {
		return d, e
	}
	old, e := canvas.ReadStudy(r, dir)
	if e != nil {
		return d, e
	}
	if old.Revision != d.Revision || d.BaseHash != "" && d.BaseHash != old.BaseHash {
		return d, ErrStudyConflict
	}
	// Decisions are daemon-owned. Ordinary card edits cannot erase or forge receipts.
	d.DeskDecisions = old.DeskDecisions
	if decision != nil {
		d.Version = max(d.Version, canvas.DeskDecisionFormat)
		d.DeskDecisions = append([]DeskDecision(nil), old.DeskDecisions...)
		replaced := false
		for i, current := range d.DeskDecisions {
			if current.ID == decision.ID {
				d.DeskDecisions[i] = *decision
				replaced = true
				break
			}
		}
		if !replaced {
			d.DeskDecisions = append(d.DeskDecisions, *decision)
		}
	}
	for _, object := range d.Objects {
		if object.Origin != nil {
			if _, exists := l.Native.Snapshot().Canvases[object.Origin.CanvasID]; !exists {
				retained := false
				for _, prior := range old.Objects {
					if prior.ID == object.ID && prior.Origin != nil && *prior.Origin == *object.Origin {
						retained = true
						break
					}
				}
				if !retained {
					return d, ErrStudyInvalid
				}
			}
		}
		if id == "" {
			switch object.Type {
			case "text", "pdf", "pdfdoc", "image", "video", "conversation":
			case "practice":
				if object.Generation != "desk-quiz" || !canvas.ValidStudyID(object.DocumentID) {
					return d, ErrStudyInvalid
				}
			default:
				return d, ErrStudyInvalid
			}
			if object.OriginalPath != "" || object.SourceLectureID != "" || object.Generation == "linked-note" {
				return d, ErrStudyInvalid
			}
			for _, a := range object.Sources {
				if (a.WorkspaceID != "" && a.WorkspaceID != boardMeta.ID) || a.SourceLectureID != "" || a.OriginalPath != "" {
					return d, ErrStudyInvalid
				}
			}
		}
		if object.Type == "video" && object.OriginalPath != "" && object.Path == "" {
			f, err := l.StudyCourseSource(ctx, id, object.OriginalPath)
			if err != nil && !errors.Is(err, os.ErrNotExist) {
				return d, err
			}
			if f != nil {
				f.Close()
			}
		}
	}
	if e = canvas.ValidateStudy(d, r, dir, id == ""); e != nil {
		return d, e
	}
	if old.Version > d.Version {
		return d, ErrStudyInvalid
	}
	if d.Version < canvas.StudyPositionLockFormat {
		for _, card := range old.Objects {
			if card.PositionLocked {
				return d, ErrStudyInvalid
			}
		}
	}
	d.Camera = old.Camera
	d.Revision++
	d.BaseHash = ""
	b, e := json.Marshal(d)
	if e != nil {
		return d, e
	}
	if len(b) > StudyDocumentLimit {
		return d, ErrStudyLimit
	}
	board, e := r.OpenRoot(dir)
	if e != nil {
		return d, e
	}
	defer board.Close()
	var v canvasfiles.View
	if decision != nil {
		v, e = canvasfiles.SaveDeskChange(board, old.BaseHash, decision.ID, b, patches...)
	} else {
		v, e = canvasfiles.SaveCurrent(board, old.BaseHash, b)
	}
	if errors.Is(e, canvasfiles.ErrConflict) || errors.Is(e, canvasfiles.ErrIncomplete) {
		return d, errors.Join(ErrStudyConflict, e)
	}
	if e != nil {
		return d, e
	}
	d.BaseHash = v.Token
	if l.PublishInk != nil {
		scope := boardMeta.ID
		if delta := canvas.InkChanges(old, d); len(delta) > 0 {
			l.PublishInk(canvas.StudyHash(scope), delta)
		}
	}
	return d, nil
}

// ImportStudyAsset converts in a private temporary directory and publishes the entire asset set with one rename.
func (l *Library) ImportStudyAsset(ctx context.Context, id, name string, reader io.Reader) (StudyImport, error) {
	return l.importStudyAsset(ctx, id, name, reader, false, false)
}
func (l *Library) ImportStudyModule(ctx context.Context, id, name string, reader io.Reader) (StudyImport, error) {
	return l.importStudyAsset(ctx, id, name, reader, true, false)
}
func (l *Library) ImportNotebookAsset(ctx context.Context, id, name string, reader io.Reader, paged bool) (StudyImport, error) {
	return l.importStudyAsset(ctx, id, name, reader, paged, true)
}
func (l *Library) importStudyAsset(ctx context.Context, id, name string, reader io.Reader, paged, standalone bool) (StudyImport, error) {
	l.entities.Lock()
	var r *os.Root
	var dir string
	var e error
	if standalone {
		r, dir, e = l.notebookRoot(id)
	} else {
		r, dir, e = l.studyRoot(ctx, id)
	}
	l.entities.Unlock()
	if e != nil {
		return StudyImport{}, e
	}
	defer r.Close()
	if !paged && strings.EqualFold(path.Ext(name), ".pdf") {
		return l.importStudyAssetAt(ctx, r, dir, name, reader, false, nil)
	}
	return l.importMaterial(ctx, r, dir, name, reader)
}

// A draft records only newly published, private batches for rollback by its owning decision.
func (l *Library) importStudyAssetAt(ctx context.Context, r *os.Root, dir, name string, reader io.Reader, paged bool, created *[]string) (StudyImport, error) {
	var out StudyImport
	ext := strings.ToLower(filepath.Ext(name))
	kind := ""
	switch ext {
	case ".png", ".jpg", ".jpeg", ".webp", ".gif":
		kind = "image"
	case ".pdf":
		kind = "pdf"
	case ".txt", ".md", ".markdown", ".vtt", ".srt":
		kind = "text"
	case ".doc", ".docx", ".ppt", ".pptx":
		kind = "office"
	case ".mp4", ".mov", ".m4v", ".webm", ".mkv", ".m4a", ".wav", ".ogg", ".mp3":
		kind = "video"
	default:
		kind = "file"
		if len(ext) > 20 || strings.Trim(ext, ".abcdefghijklmnopqrstuvwxyz0123456789_+-") != "" || ext == "." {
			ext = ".bin"
		}
	}
	if kind == "office" {
		return l.importOriginal(ctx, r, dir, name, ext, "text", reader, created)
	}
	if kind == "video" || kind == "file" {
		return l.importOriginal(ctx, r, dir, name, ext, kind, reader, created)
	}
	temp, e := os.MkdirTemp("", "coursive-study-import-")
	if e != nil {
		return out, e
	}
	defer os.RemoveAll(temp)
	source := filepath.Join(temp, "source"+ext)
	f, e := vault.CreateInput(temp, "source"+ext)
	if e != nil {
		return out, e
	}
	n, e := io.Copy(f, io.LimitReader(reader, StudyAssetLimit+1))
	ce := f.Close()
	if e == nil {
		e = ce
	}
	if e != nil {
		return out, e
	}
	if n > StudyAssetLimit {
		return out, ErrStudyLimit
	}
	if n == 0 {
		return out, fmt.Errorf("%w：空文件", ErrStudyInvalid)
	}
	object := StudyObject{ID: canvas.StudyID(), Type: kind, Layer: "main", W: 600, H: 440, Title: Sanitize(name, "素材")}
	switch kind {
	case "text":
		b, e := os.ReadFile(source)
		if e != nil {
			return out, e
		}
		if len(b) > 800000 {
			return out, ErrStudyLimit
		}
		if !utf8.Valid(b) {
			return out, fmt.Errorf("%w：文字文件须为 UTF-8", ErrStudyInvalid)
		}
		object.Text = string(b)
		if ext == ".md" || ext == ".markdown" || longReadingText(object.Text) {
			object.W, object.H = 600, 850
		}
		out.Objects = []StudyObject{object}
	case "pdf":
		if paged {
			page, e := l.renderPage(ctx, source, temp, 1)
			if e != nil {
				return out, e
			}
			object.PageAspect = float64(page.Width) / float64(page.Height)
			object.Type = "pdfdoc"
			object.Path = page.File
			object.Text = page.Text
			object.Page = 1
			object.PageCount = page.Count
			object.TextBoxes = page.Boxes
			object.W = 600
			object.H = 600*float64(page.Height)/float64(page.Width) + 86
			out.Objects = []StudyObject{object}
			break
		}
		if e = l.renderPDF(ctx, source, temp); e != nil {
			return out, e
		}
		b, e := os.ReadFile(filepath.Join(temp, "pages.json"))
		if e != nil {
			return out, e
		}
		var pages []struct {
			File   string `json:"file"`
			Width  int    `json:"width"`
			Height int    `json:"height"`
			Text   string `json:"text"`
		}
		if e = json.Unmarshal(b, &pages); e != nil {
			return out, e
		}
		if len(pages) < 1 || len(pages) > 100 {
			return out, ErrStudyLimit
		}
		for i, p := range pages {
			if path.Base(p.File) != p.File || !strings.HasSuffix(p.File, ".png") || p.Width < 1 || p.Height < 1 || int64(p.Width)*int64(p.Height) > 2100000 || len(p.Text) > 800000 {
				return out, ErrStudyLimit
			}
			a := object
			a.ID = canvas.StudyID()
			a.Path = p.File
			a.Title = fmt.Sprintf("%s · %d", object.Title, i+1)
			a.W = 600
			a.H = 600 * float64(p.Height) / float64(p.Width)
			a.Text = p.Text
			a.Page = i + 1
			a.Y = float64(i) * (a.H + 50)
			out.Objects = append(out.Objects, a)
		}
	case "image":
		object.W, object.H = canvas.ImageReadingSize(source)
		object.Path = "source" + ext
		out.Objects = []StudyObject{object}
	}
	if e = canvas.CheckedStudyDir(r, dir+"/study-assets", true); e != nil {
		return out, e
	}
	batch := canvas.StudyID()
	stage := dir + "/study-assets/." + batch
	dest := dir + "/study-assets/" + batch
	if e = vault.At(r).Mkdir(stage, 0700); e != nil {
		return out, e
	}
	defer vault.At(r).RemoveAll(stage)
	entries, e := os.ReadDir(temp)
	if e != nil {
		return out, e
	}
	var total int64
	for _, en := range entries {
		if en.IsDir() || en.Type()&os.ModeSymlink != 0 {
			return out, ErrStudyInvalid
		}
		if en.Name() == "pages.json" || paged && kind == "pdf" && en.Name() != "source"+ext {
			continue
		}
		s, e := en.Info()
		if e != nil {
			return out, e
		}
		total += s.Size()
		if total > 400<<20 {
			return out, ErrStudyLimit
		}
		src, e := os.Open(filepath.Join(temp, en.Name()))
		if e != nil {
			return out, e
		}
		dst, e := vault.At(r).OpenFile(stage+"/"+en.Name(), os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0600)
		if e != nil {
			src.Close()
			return out, e
		}
		_, e = io.Copy(dst, src)
		src.Close()
		ce = dst.Close()
		if e == nil {
			e = ce
		}
		if e != nil {
			return out, e
		}
	}
	if e = ctx.Err(); e != nil {
		return out, e
	}
	if e = vault.At(r).Rename(stage, dest); e != nil {
		return out, e
	}
	if created != nil {
		*created = append(*created, dest)
	}
	for i := range out.Objects {
		if paged && kind == "pdf" {
			card := &out.Objects[i]
			if err := canvas.CheckedStudyDir(r, studyPDFCacheDir(dir, dest+"/source"+ext), true); err != nil {
				return out, err
			}
			if created != nil {
				*created = append(*created, studyPDFCacheDir(dir, dest+"/source"+ext))
			}
			b, err := os.ReadFile(filepath.Join(temp, card.Path))
			if err != nil {
				return out, err
			}
			card.Path = studyPDFCacheDir(dir, dest+"/source"+ext) + "/" + card.Path
			if err = filecommit.PrivateBytes(r, card.Path, b); err != nil {
				return out, err
			}
		} else if out.Objects[i].Path != "" {
			out.Objects[i].Path = dest + "/" + out.Objects[i].Path
		}
		out.Objects[i].Source = dest + "/source" + ext
		out.Objects[i].DocumentID = batch
	}
	return out, nil
}

func (l *Library) StudySource(ctx context.Context, id, rel string) (*os.File, error) {
	defer l.entities.Acquire(l.boardKey(id))()
	r, dir, e := l.studyRoot(ctx, id)
	if e != nil {
		return nil, e
	}
	defer r.Close()
	if strings.HasPrefix(rel, "spaces/") {
		base := path.Dir(path.Dir(dir)) + "/"
		if local, ok := strings.CutPrefix(rel, base); ok && strings.HasPrefix(local, "materials/") {
			if !canvas.IsStandalone(ctx, id) {
				assets, err := l.Store.Assets(ctx, id)
				if err != nil {
					return nil, err
				}
				for _, a := range assets {
					if a.Path == rel {
						return vault.OpenFile(r, rel)
					}
				}
			}
			return nil, ErrStudyInvalid
		}
	}
	return canvas.OpenStudySource(r, dir, rel)
}

func (l *Library) ApplySyncFiles(fn func() error) error {
	l.entities.Lock()
	defer l.entities.Unlock()
	l.commits.Lock()
	defer l.commits.Unlock()
	return fn()
}
