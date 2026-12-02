package library

import (
	"context"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"os"
	"path"
	"path/filepath"
	"strings"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/mineru"
	"github.com/walkerkiller/coursive/daemon/internal/store"
)

// Both entry points hand the parser a private copy of an already opened file.
type MaterialParser interface {
	Status() mineru.Status
	Parse(context.Context, string, string, mineru.Progress) (int, string, error)
}

func (l *Library) PrepareFolderPDF(ctx context.Context, id, rel string, parser MaterialParser) (ParseInfo, error) {
	var out ParseInfo
	if !validMaterialPath(rel, false) || !strings.EqualFold(path.Ext(rel), ".pdf") {
		return out, ErrStudyInvalid
	}
	l.studyMu.Lock()
	folder, _, err := l.canvasFolderRoot(ctx, id)
	l.studyMu.Unlock()
	if err != nil {
		return out, err
	}
	defer folder.Close()
	source, err := openPublicMaterial(folder, rel)
	if err != nil {
		return out, err
	}
	defer source.Close()
	directory := l.Rel(folder.Name())
	if !validMaterialPath(directory, false) || path.Base(directory) != "materials" {
		return out, ErrStudyInvalid
	}
	return l.prepareMaterial(ctx, source, path.Base(rel), path.Dir(directory)+"/.coursive/mineru", parser, nil)
}

func (l *Library) PrepareCourseware(ctx context.Context, a store.Asset, parser MaterialParser, progress mineru.Progress) (ParseInfo, error) {
	var out ParseInfo
	lec, err := l.Store.Lecture(ctx, a.LectureID)
	if err != nil {
		return out, err
	}
	if a.Kind != "courseware" || lec.Dir == "" || !validMaterialPath(a.Path, false) || !strings.HasPrefix(a.Path, lec.Dir+"/") {
		return out, ErrStudyInvalid
	}
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return out, err
	}
	defer root.Close()
	source, err := openPublicMaterial(root, a.Path)
	if err != nil {
		return out, err
	}
	defer source.Close()
	return l.prepareMaterial(ctx, source, path.Base(a.Path), ParsedDir(a.Path), parser, progress)
}

func (l *Library) prepareMaterial(ctx context.Context, source *os.File, label, cacheRel string, parser MaterialParser, progress mineru.Progress) (ParseInfo, error) {
	var out ParseInfo
	settings := parser.Status()
	stat, err := source.Stat()
	if err != nil {
		return out, err
	}
	if stat.Size() > settings.MaxBytes || stat.Size() > mineru.MaxBytes {
		return out, ErrStudyLimit
	}
	temp, err := os.MkdirTemp("", "coursive-material-parse-")
	if err != nil {
		return out, err
	}
	defer os.RemoveAll(temp)
	local, err := os.OpenRoot(temp)
	if err != nil {
		return out, err
	}
	defer local.Close()
	// Keep provider inputs and outputs distinct even when a file is named "result".
	if err := local.Mkdir("input", 0700); err != nil {
		return out, err
	}
	inputDir, err := local.OpenRoot("input")
	if err != nil {
		return out, err
	}
	defer inputDir.Close()
	if err := copyMaterialSnapshot(ctx, source, inputDir, label); err != nil {
		return out, err
	}
	in, err := inputDir.Open(label)
	if err != nil {
		return out, err
	}
	h := sha256.New()
	recipe, err := json.Marshal(settings.Options)
	if err != nil {
		in.Close()
		return out, err
	}
	fmt.Fprintf(h, "MinerU/1/%s/%s/%s\x00", settings.Mode, path.Ext(label), recipe)
	_, err = io.Copy(h, localUploadReader{ctx, in})
	in.Close()
	if err != nil {
		return out, err
	}
	key := fmt.Sprintf("%x", h.Sum(nil))
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return out, err
	}
	defer root.Close()
	// A generated cache may be recreated; a removed canvas or source directory
	// must not be created again while parsing.
	base, suffix, ok := strings.Cut(cacheRel, "/.coursive/")
	if !ok {
		return out, ErrStudyInvalid
	}
	cache, err := openMaterialDirectory(root, base)
	if err != nil {
		return out, err
	}
	for _, part := range strings.Split(".coursive/"+suffix, "/") {
		next, e := childMaterialDirectory(cache, part)
		cache.Close()
		if e != nil {
			return out, e
		}
		cache = next
	}
	defer cache.Close()
	for {
		ready := make(chan struct{})
		existing, busy := l.materialParses.LoadOrStore(cacheRel+"/"+key, ready)
		if busy {
			select {
			case <-ctx.Done():
				return out, ctx.Err()
			case <-existing.(chan struct{}):
				continue
			}
		}
		defer func() { l.materialParses.Delete(cacheRel + "/" + key); close(ready) }()
		break
	}
	md := cacheRel + "/" + key + "/full.md"
	if previous, e := openMaterialDirectory(cache, key); e == nil {
		e = readCanvasJSON(previous, "parse.json", &out)
		if e == nil {
			if out.MD != md || out.State != "done" {
				previous.Close()
				return ParseInfo{}, ErrStudyInvalid
			}
			f, err := openPublicMaterial(previous, "full.md")
			if err == nil {
				f.Close()
				previous.Close()
				return out, nil
			}
			e = err
		}
		previous.Close()
		if !errors.Is(e, os.ErrNotExist) {
			return ParseInfo{}, e
		}
		// Only this exact, generated content key is rebuildable.
		if e = cache.RemoveAll(key); e != nil {
			return ParseInfo{}, e
		}
	} else if !errors.Is(e, os.ErrNotExist) {
		return out, e
	}
	if progress == nil {
		progress = func(string, float64) {}
	}
	pages, mode, err := parser.Parse(ctx, filepath.Join(temp, "input", label), filepath.Join(temp, "result"), progress)
	if err != nil {
		return out, err
	}
	result, err := local.OpenRoot("result")
	if err != nil {
		return out, err
	}
	defer result.Close()
	stage := ".parse-" + studyID()
	if err = cache.Mkdir(stage, 0700); err != nil {
		return out, err
	}
	defer cache.RemoveAll(stage)
	staged, err := cache.OpenRoot(stage)
	if err != nil {
		return out, err
	}
	defer staged.Close()
	var size int64
	count := 0
	err = fs.WalkDir(result.FS(), ".", func(rel string, entry fs.DirEntry, e error) error {
		if e != nil || rel == "." {
			return e
		}
		if e = ctx.Err(); e != nil {
			return e
		}
		if !validMaterialPath(rel, false) || entry.Type()&os.ModeSymlink != 0 {
			return ErrStudyInvalid
		}
		count++
		if count > 10000 {
			return ErrStudyLimit
		}
		if entry.IsDir() {
			return staged.Mkdir(rel, 0700)
		}
		if rel == "parse.json" || !entry.Type().IsRegular() {
			return ErrStudyInvalid
		}
		f, e := openPublicMaterial(result, rel)
		if e != nil {
			return e
		}
		defer f.Close()
		fi, e := f.Stat()
		if e != nil {
			return e
		}
		size += fi.Size()
		if size > 512<<20 {
			return ErrStudyLimit
		}
		return copyMaterialSnapshot(ctx, f, staged, rel)
	})
	if err != nil {
		return out, err
	}
	f, err := openPublicMaterial(staged, "full.md")
	if err != nil {
		return out, err
	}
	f.Close()
	out = ParseInfo{State: "done", Pages: pages, Mode: mode, MD: md, At: time.Now().Unix()}
	b, err := json.Marshal(out)
	if err != nil {
		return out, err
	}
	if err = writeStudyBytes(staged, "parse.json", b); err != nil {
		return out, err
	}
	current, err := openMaterialDirectory(root, cacheRel)
	if err != nil {
		return out, err
	}
	defer current.Close()
	a, err := cache.Stat(".")
	if err != nil {
		return out, err
	}
	other, err := current.Stat(".")
	if err != nil || !os.SameFile(a, other) {
		return out, ErrStudyConflict
	}
	if err = ctx.Err(); err != nil {
		return out, err
	}
	return out, moveMaterialEntry(cache, stage, current, key)
}

// Only display artifacts use /files. Temporary inputs and cache receipts stay private.
func (l *Library) OpenDerivedMaterial(rel string) (*os.File, bool, error) {
	base, inner, derived := strings.Cut(rel, "/.coursive/")
	if !derived {
		return nil, false, nil
	}
	if !validMaterialPath(base, false) || !validMaterialPath(inner, false) ||
		(!strings.HasPrefix(base, "courses/") && !strings.HasPrefix(base, "notebooks/")) {
		return nil, true, ErrStudyInvalid
	}
	ext := strings.ToLower(path.Ext(inner))
	image := ext == ".png" || ext == ".jpg" || ext == ".jpeg" || ext == ".webp" || ext == ".gif"
	isFrame := path.Dir(inner) == "media" && ext == ".png" && parseKey.MatchString(strings.TrimSuffix(path.Base(inner), ext))
	isPaper := strings.HasPrefix(inner, "mineru/") && (image || path.Base(inner) == "full.md")
	if !isFrame && !isPaper {
		return nil, true, ErrStudyInvalid
	}
	r, err := os.OpenRoot(l.Root)
	if err != nil {
		return nil, true, err
	}
	defer r.Close()
	f, err := openPublicMaterial(r, rel)
	return f, true, err
}
