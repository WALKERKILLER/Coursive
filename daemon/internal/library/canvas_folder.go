package library

import (
	"context"
	"errors"
	"github.com/walkerkiller/coursive/daemon/internal/vault"
	"io"
	"os"
	"path"
	"sort"
	"strings"

	"github.com/walkerkiller/coursive/daemon/internal/canvas"
)

// The public tree contains originals. Study documents and internal sidecars
// live beside it and cannot be reached through a user-supplied relative path.
const materialDirectoryMarker = ".coursive-directory"

type CanvasFolderItem struct {
	DeskVersion string `json:"-"`
	Path        string `json:"path"`
	Directory   bool   `json:"directory"`
	Size        int64  `json:"size"`
}

type CanvasFolderListing struct {
	LibraryDir string             `json:"library_dir"`
	Truncated  bool               `json:"truncated,omitempty"`
	Owner      string             `json:"owner_canvas_id"`
	Path       string             `json:"path"`
	Items      []CanvasFolderItem `json:"items"`
}

// The caller holds entities. Material operations never publish a canvas edit.
func (l *Library) materialOwner(ctx context.Context, root *os.Root, id string) (canvasRef, error) {
	g := l.Native.Snapshot()
	if s, ok := g.Spaces[id]; ok {
		course, _ := l.SpaceCourse(s.ID)
		return canvasRef{id: id, space: id, course: course, dir: s.Dir()}, nil
	}
	ref, err := l.canvasRefLocked(ctx, root, id)
	if err != nil {
		return ref, err
	}
	ref.dir = g.Spaces[ref.space].Dir()
	return ref, nil
}

func (l *Library) canvasFolderRoot(ctx context.Context, id string) (*os.Root, string, error) {
	return l.openCanvasFolderRoot(ctx, id, true)
}

func (l *Library) openCanvasFolderRoot(ctx context.Context, id string, initialize bool) (*os.Root, string, error) {
	library, err := os.OpenRoot(l.Root)
	if err != nil {
		return nil, "", err
	}
	defer library.Close()
	ref, err := l.materialOwner(ctx, library, id)
	if err != nil {
		return nil, "", err
	}
	dir, owner, course := ref.dir, ref.space, ref.course
	if !canvas.ValidMaterialPath(dir, false) {
		return nil, "", ErrStudyInvalid
	}
	parent, err := canvas.OpenMaterialDirectory(library, dir)
	if err != nil {
		return nil, "", err
	}
	defer parent.Close()
	if _, err = parent.Lstat("materials"); errors.Is(err, os.ErrNotExist) {
		if !initialize {
			return nil, "", os.ErrNotExist
		}
		if err = initializeMaterialFolder(parent, course != ""); err != nil {
			return nil, "", err
		}
	} else if err != nil {
		return nil, "", err
	}
	root, err := canvas.OpenMaterialDirectory(parent, "materials")
	return root, owner, err
}

func initializeMaterialFolder(parent *os.Root, course bool) error {
	if !course {
		return folderConflict(vault.At(parent).Mkdir("materials", 0700))
	}
	stage := ".materials-" + canvas.StudyID()
	if err := vault.At(parent).Mkdir(stage, 0700); err != nil {
		return err
	}
	defer vault.At(parent).RemoveAll(stage)
	for _, name := range []string{"录像", "课件", "作业与考试"} {
		if err := vault.At(parent).Mkdir(stage+"/"+name, 0700); err != nil {
			return err
		}
		if err := vault.At(parent).WriteFile(stage+"/"+name+"/"+materialDirectoryMarker, nil, 0600); err != nil {
			return err
		}
	}
	return folderConflict(moveMaterialEntry(parent, stage, parent, "materials"))
}

func (l *Library) CanvasFolder(ctx context.Context, id, rel string) (CanvasFolderListing, error) {
	return l.listMaterialFolder(ctx, id, rel, true)
}

func (l *Library) listMaterialFolder(ctx context.Context, id, rel string, initialize bool) (CanvasFolderListing, error) {
	var out CanvasFolderListing
	if !canvas.ValidMaterialPath(rel, true) {
		return out, ErrStudyInvalid
	}
	l.entities.Lock()
	root, owner, err := l.openCanvasFolderRoot(ctx, id, initialize)
	l.entities.Unlock()
	if !initialize && rel == "" && errors.Is(err, os.ErrNotExist) {
		return CanvasFolderListing{Items: []CanvasFolderItem{}}, nil
	}
	if err != nil {
		return out, err
	}
	defer root.Close()
	dir, err := canvas.OpenMaterialDirectory(root, rel)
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
	if !canvas.ValidMaterialPath(relative, false) {
		return out, ErrStudyInvalid
	}
	out = CanvasFolderListing{Owner: owner, LibraryDir: relative, Path: rel, Items: []CanvasFolderItem{}}
	for _, entry := range entries {
		key := path.Join(rel, entry.Name())
		if !canvas.ValidMaterialPath(key, false) || entry.Type()&os.ModeSymlink != 0 {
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
	if !canvas.ValidMaterialPath(rel, false) {
		return item, ErrStudyInvalid
	}
	l.entities.Lock()
	defer l.entities.Unlock()
	root, _, err := l.canvasFolderRoot(ctx, id)
	if err != nil {
		return item, err
	}
	defer root.Close()
	parent, err := canvas.OpenMaterialDirectory(root, path.Dir(rel))
	if err != nil {
		return item, err
	}
	defer parent.Close()
	stage := ".folder-" + canvas.StudyID()
	if err := vault.At(parent).Mkdir(stage, 0700); err != nil {
		return item, err
	}
	defer vault.At(parent).RemoveAll(stage)
	if err := vault.At(parent).WriteFile(stage+"/"+materialDirectoryMarker, nil, 0600); err != nil {
		return item, err
	}
	err = moveMaterialEntry(parent, stage, parent, path.Base(rel))
	return CanvasFolderItem{Path: rel, Directory: true}, folderConflict(err)
}

func (l *Library) OpenFolderMaterial(ctx context.Context, id, rel string) (*os.File, error) {
	if !canvas.ValidMaterialPath(rel, false) {
		return nil, ErrStudyInvalid
	}
	l.entities.Lock()
	defer l.entities.Unlock()
	root, _, err := l.openCanvasFolderRoot(ctx, id, false)
	if err != nil {
		return nil, err
	}
	defer root.Close()
	return openRegularPath(root, rel)
}

// OpenSpaceFile recognizes only material roots registered by the library.
func (l *Library) OpenSpaceFile(rel string) (*os.File, bool, error) {
	parts := strings.Split(rel, "/")
	// Canvas image widgets use the relative reference persisted on the card.
	// Resolve only exact catalog entries. Neither a guessed filename nor a
	// sibling path inside an existing material is a valid reference.
	if parts[0] == "materials" {
		if len(parts) != 3 {
			return nil, true, ErrStudyInvalid
		}
		g := l.Native.Snapshot()
		m, ok := g.Materials[parts[1]]
		if !ok || m.Path != rel {
			return nil, true, os.ErrNotExist
		}
		rel = g.Spaces[m.SpaceID].Dir() + "/" + m.Path
		parts = strings.Split(rel, "/")
	}
	if len(parts) < 4 || parts[0] != "spaces" || parts[2] != "materials" {
		return nil, false, nil
	}
	known := false
	for _, s := range l.Native.Snapshot().Spaces {
		if s.Key == parts[1] {
			known = true
			break
		}
	}
	if !known {
		return nil, true, ErrStudyInvalid
	}
	const at = 2
	leaf := strings.Join(parts[at+1:], "/")
	if !canvas.ValidMaterialPath(leaf, false) {
		return nil, true, ErrStudyInvalid
	}
	r, err := os.OpenRoot(l.Root)
	if err != nil {
		return nil, true, err
	}
	defer r.Close()
	dir, err := canvas.OpenMaterialDirectory(r, strings.Join(parts[:at+1], "/"))
	if err != nil {
		return nil, true, err
	}
	defer dir.Close()
	file, err := openRegularPath(dir, leaf)
	return file, true, err
}

// Callers establish which relative paths they may read. Pin every parent
// directory and verify that the opened file is the regular file inspected.
func openRegularPath(root *os.Root, rel string) (*os.File, error) {
	dir, err := canvas.OpenMaterialDirectory(root, path.Dir(rel))
	if err != nil {
		return nil, err
	}
	defer dir.Close()
	return canvas.OpenRootedRegularFile(dir, path.Base(rel))
}

// Upload can run alongside handwriting saves. Publish only if the destination
// is still attached at the same path after all bytes have been written.
func (l *Library) UploadFolderMaterial(ctx context.Context, id, rel string, src io.Reader) (CanvasFolderItem, error) {
	return l.uploadFolderMaterial(ctx, id, rel, src, false)
}
func (l *Library) UploadDeskTranscript(ctx context.Context, id, rel string, src io.Reader) (CanvasFolderItem, error) {
	return l.uploadFolderMaterial(ctx, id, rel, src, true)
}
func (l *Library) uploadFolderMaterial(ctx context.Context, id, rel string, src io.Reader, versioned bool) (CanvasFolderItem, error) {
	var item CanvasFolderItem
	if !canvas.ValidMaterialPath(rel, false) {
		return item, ErrStudyInvalid
	}
	openParent := func() (*os.Root, error) {
		root, _, err := l.canvasFolderRoot(ctx, id)
		if err != nil {
			return nil, err
		}
		defer root.Close()
		return canvas.OpenMaterialDirectory(root, path.Dir(rel))
	}
	l.entities.Lock()
	dir, err := openParent()
	l.entities.Unlock()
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
	stage := ".upload-" + canvas.StudyID()
	f, err := vault.At(dir).OpenFile(stage, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0600)
	if err != nil {
		return item, err
	}
	defer vault.At(dir).Remove(stage)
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
	l.entities.Lock()
	defer l.entities.Unlock()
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
	item = CanvasFolderItem{Path: rel, Size: n}
	if versioned {
		item.DeskVersion, err = entryFingerprint(ctx, dir, name)
	}
	return item, err
}

func (l *Library) MoveFolderMaterial(ctx context.Context, id, from, to string) (CanvasFolderItem, error) {
	var item CanvasFolderItem
	if !canvas.ValidMaterialPath(from, false) || !canvas.ValidMaterialPath(to, false) || strings.HasPrefix(to, from+"/") {
		return item, ErrStudyInvalid
	}
	l.entities.Lock()
	defer l.entities.Unlock()
	root, _, err := l.canvasFolderRoot(ctx, id)
	if err != nil {
		return item, err
	}
	defer root.Close()
	src, err := canvas.OpenMaterialDirectory(root, path.Dir(from))
	if err != nil {
		return item, err
	}
	defer src.Close()
	dst, err := canvas.OpenMaterialDirectory(root, path.Dir(to))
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

// Caller holds spaceMu and has validated the active course and relative path.
func (l *Library) movePersonalMaterial(ctx context.Context, course, rel string) error {
	root, _, err := l.openCanvasFolderRoot(ctx, l.PersonalSpace(), false)
	if err != nil {
		return err
	}
	defer root.Close()
	src, err := canvas.OpenMaterialDirectory(root, path.Dir(rel))
	if err != nil {
		return err
	}
	defer src.Close()
	name := path.Base(rel)
	info, err := src.Lstat(name)
	if err != nil {
		return err
	}
	if !info.Mode().IsRegular() {
		return ErrStudyInvalid
	}
	dst, _, err := l.canvasFolderRoot(ctx, course)
	if err != nil {
		return err
	}
	defer dst.Close()
	if err := ctx.Err(); err != nil {
		return err
	}
	return folderConflict(moveMaterialEntry(src, name, dst, name))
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
