package library

import (
	"context"
	"errors"
	"io"
	"io/fs"
	"os"
	"path"
	"sort"
	"strings"
	"unicode"
	"unicode/utf8"

	"github.com/walkerkiller/coursive/daemon/internal/materialtree"
)

// The public tree contains originals. Study documents and internal sidecars
// live beside it and cannot be reached through a user-supplied relative path.
type CanvasFolderItem struct {
	Path      string `json:"path"`
	Directory bool   `json:"directory"`
	Size      int64  `json:"size"`
}

type CanvasFolderListing struct {
	LibraryDir string             `json:"library_dir"`
	Truncated  bool               `json:"truncated,omitempty"`
	Owner      string             `json:"owner_canvas_id"`
	Path       string             `json:"path"`
	Items      []CanvasFolderItem `json:"items"`
}

func validMaterialPath(rel string, allowRoot bool) bool {
	if rel == "" {
		return allowRoot
	}
	if !utf8.ValidString(rel) || len(rel) > 4096 || !fs.ValidPath(rel) || strings.Count(rel, "/") >= 96 {
		return false
	}
	for _, part := range strings.Split(rel, "/") {
		if len(part) > 255 || strings.HasPrefix(part, ".") || strings.HasSuffix(part, ".") || strings.HasSuffix(part, " ") ||
			strings.ContainsAny(part, `\:*?"<>|`) || strings.IndexFunc(part, unicode.IsControl) >= 0 {
			return false
		}
		base, _, _ := strings.Cut(part, ".")
		switch strings.ToUpper(strings.TrimRight(base, " ")) {
		case "CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$", "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8", "COM9", "COM¹", "COM²", "COM³", "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9", "LPT¹", "LPT²", "LPT³":
			return false
		}
	}
	return true
}

// Pin each directory independently. A symlink swap inside the library must
// never redirect a material operation to a sibling canvas or a private sidecar.
func openMaterialDirectory(root *os.Root, rel string) (*os.Root, error) {
	dir, err := root.OpenRoot(".")
	if err != nil {
		return nil, err
	}
	if rel == "" || rel == "." {
		return dir, nil
	}
	for _, part := range strings.Split(rel, "/") {
		before, err := dir.Lstat(part)
		if err != nil || !before.IsDir() {
			dir.Close()
			if err == nil {
				err = ErrStudyInvalid
			}
			return nil, err
		}
		next, err := dir.OpenRoot(part)
		dir.Close()
		if err != nil {
			return nil, err
		}
		after, err := next.Stat(".")
		if err != nil || !os.SameFile(before, after) {
			next.Close()
			return nil, ErrStudyInvalid
		}
		dir = next
	}
	return dir, nil
}

// The caller holds studyMu. Material operations never publish a canvas edit.
func (l *Library) canvasFolderRoot(ctx context.Context, id string) (*os.Root, string, error) {
	h, binding, err := l.folderOwner(ctx, id)
	if err != nil {
		return nil, "", err
	}
	defer h.Root.Close()
	dir, owner, course := h.Dir, h.CanonicalID, binding.Course
	if h.Kind == "lecture" {
		lec, err := l.Store.Lecture(ctx, h.LectureID)
		if err != nil {
			return nil, "", err
		}
		course = lec.CourseID
	}
	if course != "" {
		c, err := l.Store.Course(ctx, course)
		if err != nil {
			return nil, "", err
		}
		dir, err = l.canvasCourseDir(ctx, h.Root, c)
		if err != nil {
			return nil, "", err
		}
		owner = "nb:" + (canvasFolderBinding{Course: course}).notebookID()
	}
	parent, err := openMaterialDirectory(h.Root, dir)
	if err != nil {
		return nil, "", err
	}
	defer parent.Close()
	if _, err = parent.Lstat("materials"); errors.Is(err, os.ErrNotExist) {
		if err = initializeMaterialFolder(parent, course != ""); err != nil {
			return nil, "", err
		}
	} else if err != nil {
		return nil, "", err
	}
	root, err := openMaterialDirectory(parent, "materials")
	return root, owner, err
}

func initializeMaterialFolder(parent *os.Root, course bool) error {
	if !course {
		return folderConflict(parent.Mkdir("materials", 0700))
	}
	stage := ".materials-" + studyID()
	if err := parent.Mkdir(stage, 0700); err != nil {
		return err
	}
	defer parent.RemoveAll(stage)
	for _, name := range []string{"录像", "课件", "作业与考试"} {
		if err := parent.Mkdir(stage+"/"+name, 0700); err != nil {
			return err
		}
		if err := parent.WriteFile(stage+"/"+name+"/"+materialtree.Marker, nil, 0600); err != nil {
			return err
		}
	}
	return folderConflict(moveMaterialEntry(parent, stage, parent, "materials"))
}

func (l *Library) CanvasFolder(ctx context.Context, id, rel string) (CanvasFolderListing, error) {
	var out CanvasFolderListing
	if !validMaterialPath(rel, true) {
		return out, ErrStudyInvalid
	}
	l.studyMu.Lock()
	root, owner, err := l.canvasFolderRoot(ctx, id)
	l.studyMu.Unlock()
	if err != nil {
		return out, err
	}
	defer root.Close()
	dir, err := openMaterialDirectory(root, rel)
	if err != nil {
		return out, err
	}
	defer dir.Close()
	file, err := dir.Open(".")
	if err != nil {
		return out, err
	}
	defer file.Close()
	entries, err := file.ReadDir(-1)
	if err != nil {
		return out, err
	}
	relative := l.Rel(root.Name())
	if !validMaterialPath(relative, false) {
		return out, ErrStudyInvalid
	}
	out = CanvasFolderListing{Owner: owner, LibraryDir: relative, Path: rel, Items: []CanvasFolderItem{}}
	for _, entry := range entries {
		key := path.Join(rel, entry.Name())
		if !validMaterialPath(key, false) || entry.Type()&os.ModeSymlink != 0 {
			continue
		}
		info, err := dir.Lstat(entry.Name())
		if errors.Is(err, os.ErrNotExist) {
			continue
		}
		if err != nil {
			return out, err
		}
		if !info.IsDir() && !info.Mode().IsRegular() {
			continue
		}
		item := CanvasFolderItem{Path: key, Directory: info.IsDir()}
		if !info.IsDir() {
			item.Size = info.Size()
		}
		out.Items = append(out.Items, item)
	}
	sort.Slice(out.Items, func(i, j int) bool {
		a, b := out.Items[i], out.Items[j]
		if a.Directory != b.Directory {
			return a.Directory
		}
		return a.Path < b.Path
	})
	return out, nil
}

func folderConflict(err error) error {
	if errors.Is(err, os.ErrExist) {
		return ErrStudyConflict
	}
	return err
}

func (l *Library) CreateMaterialDirectory(ctx context.Context, id, rel string) (CanvasFolderItem, error) {
	var item CanvasFolderItem
	if !validMaterialPath(rel, false) {
		return item, ErrStudyInvalid
	}
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
	root, _, err := l.canvasFolderRoot(ctx, id)
	if err != nil {
		return item, err
	}
	defer root.Close()
	parent, err := openMaterialDirectory(root, path.Dir(rel))
	if err != nil {
		return item, err
	}
	defer parent.Close()
	stage := ".folder-" + studyID()
	if err := parent.Mkdir(stage, 0700); err != nil {
		return item, err
	}
	defer parent.RemoveAll(stage)
	if err := parent.WriteFile(stage+"/"+materialtree.Marker, nil, 0600); err != nil {
		return item, err
	}
	err = moveMaterialEntry(parent, stage, parent, path.Base(rel))
	return CanvasFolderItem{Path: rel, Directory: true}, folderConflict(err)
}

func (l *Library) OpenFolderMaterial(ctx context.Context, id, rel string) (*os.File, error) {
	if !validMaterialPath(rel, false) {
		return nil, ErrStudyInvalid
	}
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
	root, _, err := l.canvasFolderRoot(ctx, id)
	if err != nil {
		return nil, err
	}
	defer root.Close()
	return openPublicMaterial(root, rel)
}

// Legacy media viewers can keep their relative library URLs. A material path
// receives the same per-component checks as the canvas-scoped file endpoint.
func (l *Library) OpenLegacyFolderMaterial(rel string) (*os.File, bool, error) {
	parts := strings.Split(rel, "/")
	at := -1
	if len(parts) >= 3 && parts[0] == "notebooks" && notebookID.MatchString(parts[1]) && parts[2] == "materials" {
		at = 2
	}
	if len(parts) >= 3 && parts[0] == "courses" {
		for i := 2; i < len(parts); i++ {
			if parts[i] == "materials" {
				at = i
				break
			}
		}
	}
	if at < 0 {
		return nil, false, nil
	}
	leaf := strings.Join(parts[at+1:], "/")
	if !validMaterialPath(leaf, false) {
		return nil, true, ErrStudyInvalid
	}
	r, err := os.OpenRoot(l.Root)
	if err != nil {
		return nil, true, err
	}
	defer r.Close()
	dir, err := openMaterialDirectory(r, strings.Join(parts[:at+1], "/"))
	if err != nil {
		return nil, true, err
	}
	defer dir.Close()
	file, err := openPublicMaterial(dir, leaf)
	return file, true, err
}

func openPublicMaterial(root *os.Root, rel string) (*os.File, error) {
	dir, err := openMaterialDirectory(root, path.Dir(rel))
	if err != nil {
		return nil, err
	}
	defer dir.Close()
	name := path.Base(rel)
	before, err := dir.Lstat(name)
	if err != nil {
		return nil, err
	}
	if !before.Mode().IsRegular() {
		return nil, ErrStudyInvalid
	}
	f, err := dir.Open(name)
	if err != nil {
		return nil, err
	}
	current, err := f.Stat()
	if err != nil || !os.SameFile(before, current) {
		f.Close()
		return nil, ErrStudyInvalid
	}
	return f, nil
}

// Upload can run alongside handwriting saves. Publish only if the destination
// is still attached at the same path after all bytes have been written.
func (l *Library) UploadFolderMaterial(ctx context.Context, id, rel string, src io.Reader) (CanvasFolderItem, error) {
	var item CanvasFolderItem
	if !validMaterialPath(rel, false) {
		return item, ErrStudyInvalid
	}
	openParent := func() (*os.Root, error) {
		root, _, err := l.canvasFolderRoot(ctx, id)
		if err != nil {
			return nil, err
		}
		defer root.Close()
		return openMaterialDirectory(root, path.Dir(rel))
	}
	l.studyMu.Lock()
	dir, err := openParent()
	l.studyMu.Unlock()
	if err != nil {
		return item, err
	}
	defer dir.Close()
	name := path.Base(rel)
	if _, err := dir.Lstat(name); err == nil {
		return item, ErrStudyConflict
	} else if !errors.Is(err, os.ErrNotExist) {
		return item, err
	}
	stage := ".upload-" + studyID()
	f, err := dir.OpenFile(stage, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0600)
	if err != nil {
		return item, err
	}
	defer dir.Remove(stage)
	n, err := io.Copy(f, io.LimitReader(src, LocalVideoLimit+1))
	if err == nil && n > LocalVideoLimit {
		err = ErrStudyLimit
	}
	if err == nil {
		err = f.Sync()
	}
	err = errors.Join(err, f.Close())
	if err != nil {
		return item, err
	}
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
	if err = ctx.Err(); err != nil {
		return item, err
	}
	current, err := openParent()
	if err != nil {
		return item, err
	}
	defer current.Close()
	before, err := dir.Stat(".")
	if err != nil {
		return item, err
	}
	after, err := current.Stat(".")
	if err != nil || !os.SameFile(before, after) {
		return item, ErrStudyConflict
	}
	if err = moveMaterialEntry(dir, stage, dir, name); err != nil {
		return item, folderConflict(err)
	}
	return CanvasFolderItem{Path: rel, Size: n}, nil
}

func (l *Library) MoveFolderMaterial(ctx context.Context, id, from, to string) (CanvasFolderItem, error) {
	var item CanvasFolderItem
	if !validMaterialPath(from, false) || !validMaterialPath(to, false) || strings.HasPrefix(to, from+"/") {
		return item, ErrStudyInvalid
	}
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
	root, _, err := l.canvasFolderRoot(ctx, id)
	if err != nil {
		return item, err
	}
	defer root.Close()
	src, err := openMaterialDirectory(root, path.Dir(from))
	if err != nil {
		return item, err
	}
	defer src.Close()
	dst, err := openMaterialDirectory(root, path.Dir(to))
	if err != nil {
		return item, err
	}
	defer dst.Close()
	info, err := src.Lstat(path.Base(from))
	if err != nil {
		return item, err
	}
	if !info.IsDir() && !info.Mode().IsRegular() {
		return item, ErrStudyInvalid
	}
	item = CanvasFolderItem{Path: to, Directory: info.IsDir()}
	if !info.IsDir() {
		item.Size = info.Size()
	}
	if from == to {
		return item, nil
	}
	err = moveMaterialEntry(src, path.Base(from), dst, path.Base(to))
	return item, folderConflict(err)
}

func moveMaterialEntry(src *os.Root, from string, dst *os.Root, to string) error {
	a, err := src.Open(".")
	if err != nil {
		return err
	}
	defer a.Close()
	b, err := dst.Open(".")
	if err != nil {
		return err
	}
	defer b.Close()
	return renameMaterialExclusive(a, from, b, to)
}

// Never recurse into materials during a notebook deletion. The kernel's
// non-recursive rmdir also protects a Finder upload racing this operation.
func removeNotebookKeepingMaterials(h CanvasHandle) error {
	dir, err := openMaterialDirectory(h.Root, h.Dir)
	if err != nil {
		return err
	}
	defer dir.Close()
	if _, err := dir.Lstat("study-parts"); err == nil {
		return ErrStudyConflict
	} else if !errors.Is(err, os.ErrNotExist) {
		return err
	}
	if info, err := dir.Lstat("materials"); err == nil {
		if !info.IsDir() {
			return ErrStudyConflict
		}
		if err := dir.Remove("materials"); err != nil {
			return ErrStudyConflict
		}
	} else if !errors.Is(err, os.ErrNotExist) {
		return err
	}
	entries, err := fs.ReadDir(dir.FS(), ".")
	if err != nil {
		return err
	}
	for _, entry := range entries {
		if entry.Name() != "materials" && entry.Name() != "study-parts" {
			if err := dir.RemoveAll(entry.Name()); err != nil {
				return err
			}
		}
	}
	return h.Root.Remove(h.Dir)
}
