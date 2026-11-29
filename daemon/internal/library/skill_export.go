package library

import (
	"context"
	"errors"
	"fmt"
	"os"
	"path"
	"path/filepath"

	"github.com/walkerkiller/coursive/daemon/internal/filecommit"
	"github.com/walkerkiller/coursive/daemon/internal/store"
)

func (l *Library) exportSkillCourseware(ctx context.Context, target, materials string, assets []store.Asset) error {
	source, err := os.OpenRoot(l.Root)
	if err != nil {
		return err
	}
	defer source.Close()
	dest, err := os.OpenRoot(target)
	if err != nil {
		return err
	}
	defer dest.Close()
	rel, err := filepath.Rel(target, materials)
	if err != nil {
		return err
	}
	if err := checkedLibraryDir(dest, filepath.ToSlash(rel), true); err != nil {
		return err
	}
	dir, err := dest.OpenRoot(rel)
	if err != nil {
		return err
	}
	defer dir.Close()
	for _, a := range assets {
		name := path.Base(a.Path)
		if err := exportSkillMarkdown(ctx, source, dir, a, name+".md"); err != nil {
			return err
		}
		linkOrCopy(l.Abs(a.Path), filepath.Join(materials, name))
	}
	return nil
}

func exportSkillMarkdown(ctx context.Context, source, dest *os.Root, asset store.Asset, name string) error {
	if err := ctx.Err(); err != nil {
		return err
	}
	meta := CoursewareInfo(asset)
	f, _, parseErr := meta.OpenParsedMarkdown(ctx, source, asset.Path)
	if errors.Is(parseErr, ErrCoursewareUnparsed) {
		return nil
	}
	if f != nil {
		defer f.Close()
	}
	info, err := dest.Lstat(name)
	if err != nil && !errors.Is(err, os.ErrNotExist) {
		return err
	}
	if info != nil && !info.Mode().IsRegular() {
		return fmt.Errorf("%w: 导出的课件 Markdown 路径已被占用 %q", ErrStudyConflict, name)
	}
	switch {
	case parseErr == nil:
		return filecommit.Replace(dest, name, courseFileReader{ctx: ctx, file: f}, 0o644)
	case errors.Is(parseErr, os.ErrNotExist):
		if info == nil {
			return nil
		}
	case errors.Is(parseErr, ErrCoursewareStale):
		if info == nil {
			return nil
		}
		err := removeStaleSkillMarkdown(ctx, source, dest, meta, asset.Path, name, info)
		if !errors.Is(err, os.ErrNotExist) {
			return err
		}
	default:
		return parseErr
	}
	return fmt.Errorf("%w: 无法核对已导出的课件 Markdown %q", ErrStudyConflict, name)
}

// A stale export may be a hard link or a copy. An edited file keeps its name.
func removeStaleSkillMarkdown(ctx context.Context, source, dest *os.Root, meta CoursewareMeta, original, name string, info os.FileInfo) error {
	stale, err := meta.openParsedMarkdown(source, original)
	if err != nil {
		return err
	}
	defer stale.Close()
	staleInfo, err := stale.Stat()
	if err != nil {
		return err
	}
	if !os.SameFile(info, staleInfo) {
		exported, err := dest.Open(name)
		if err != nil {
			return err
		}
		got, _, err := hashCourseFile(ctx, exported)
		exported.Close()
		if err != nil {
			return err
		}
		want, _, err := hashCourseFile(ctx, stale)
		if err != nil {
			return err
		}
		if got != want {
			return fmt.Errorf("%w: 导出的课件 Markdown 已修改 %q", ErrStudyConflict, name)
		}
	}
	current, err := dest.Lstat(name)
	if err != nil {
		return err
	}
	if !os.SameFile(info, current) {
		return fileChanged(name)
	}
	if err := ctx.Err(); err != nil {
		return err
	}
	stale.Close()
	return dest.Remove(name)
}
