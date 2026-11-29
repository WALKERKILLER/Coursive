package library

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path"
	"strings"

	"github.com/walkerkiller/coursive/daemon/internal/store"
)

// RemoveCourseware removes the requested original and its derived files.
func (l *Library) RemoveCourseware(ctx context.Context, lectureID, rel string) (int64, error) {
	if rel == "" {
		return 0, fileProblem("没有这个课件")
	}
	return l.removeCourseware(ctx, lectureID, rel, false)
}

type coursewareRemovalFile struct {
	path string
	info os.FileInfo
}

func (l *Library) removeCourseware(ctx context.Context, lectureID, selected string, parsedOnly bool) (int64, error) {
	l.mirrorMu.Lock()
	defer l.mirrorMu.Unlock()
	if err := l.recoverMirrors(ctx); err != nil {
		return 0, err
	}
	lec, err := l.Store.Lecture(ctx, lectureID)
	if err != nil {
		return 0, err
	}
	assets, err := l.Courseware(ctx, lectureID)
	if err != nil {
		return 0, err
	}
	if selected != "" {
		var match []store.Asset
		for _, a := range assets {
			if a.Path == selected {
				match = []store.Asset{a}
				break
			}
		}
		if len(match) == 0 {
			return 0, fileProblem("没有这个课件")
		}
		assets = match
	}
	if len(assets) == 0 {
		return 0, nil
	}
	course, err := l.Store.Course(ctx, lec.CourseID)
	if err != nil {
		return 0, err
	}
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return 0, err
	}
	defer root.Close()

	parent := lec.Dir + "/courseware"
	var changes []store.CourseAssetChange
	var files []coursewareRemovalFile
	var freed int64
	for _, a := range assets {
		if !hasCleanCoursePath(course, a.Path) || !strings.HasPrefix(a.Path, parent+"/") {
			return 0, ErrStudyInvalid
		}
		change := store.CourseAssetChange{Before: &a}
		if parsedOnly {
			after, err := coursewareWithParse(a, nil, "")
			if err != nil {
				return 0, err
			}
			if !bytes.Equal(a.Meta, after.Meta) {
				change.After = &after
				changes = append(changes, change)
			}
		} else {
			changes = append(changes, change)
			file, n, err := readCoursewareRemovalFile(root, a.Path, false)
			if err != nil {
				return 0, err
			}
			if file.info != nil {
				files = append(files, file)
				freed += n
			}
		}
		file, n, err := readCoursewareRemovalFile(root, ParsedDir(a.Path), true)
		if err != nil {
			return 0, err
		}
		if file.info != nil {
			files = append(files, file)
			freed += n
		}
	}
	if len(changes) == 0 && len(files) == 0 {
		return 0, nil
	}
	manifest, err := l.coursewareManifest(ctx, root, course, lec, changes)
	if err != nil {
		return 0, err
	}
	var mirror *mirrorTx
	if len(files) != 0 {
		var lease *os.File
		mirror, lease, err = l.beginCoursewareStage(ctx, root, parent, removeCoursewareStage)
		if err != nil {
			return 0, err
		}
		defer lease.Close()
	} else {
		mirror = l.beginMirror()
	}
	err = l.Store.CommitCourseFiles(ctx, mirror.token(), changes, nil, func() error {
		for i, f := range files {
			current, err := root.Lstat(f.path)
			if err != nil || !os.SameFile(f.info, current) {
				return fileChanged(f.path)
			}
			to := fmt.Sprintf("%s/item-%d", mirror.j.CoursewareStage, i)
			if err := mirror.move(root, f.path, to); err != nil {
				return err
			}
		}
		return mirror.replaceRooted(root, manifest.path, manifest.before, manifest.after)
	})
	if err != nil {
		mirror.finish(ctx, err)
		return 0, err
	}
	// Account for freed bytes after the owned scratch has been removed.
	if err := l.settleMirror(context.WithoutCancel(ctx), mirror.j, true); err != nil {
		return 0, err
	}
	return freed, nil
}

func readCoursewareRemovalFile(root *os.Root, rel string, directory bool) (coursewareRemovalFile, int64, error) {
	var file coursewareRemovalFile
	if err := checkedStudyDir(root, path.Dir(rel), false); err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return file, 0, nil
		}
		return file, 0, err
	}
	info, err := root.Lstat(rel)
	switch {
	case os.IsNotExist(err):
		return file, 0, nil
	case err != nil:
		return file, 0, err
	case directory && !info.IsDir(), !directory && !info.Mode().IsRegular():
		return file, 0, fileChanged(rel)
	}
	file = coursewareRemovalFile{path: rel, info: info}
	if !directory {
		return file, info.Size(), nil
	}
	var size int64
	err = fs.WalkDir(root.FS(), rel, func(_ string, entry fs.DirEntry, err error) error {
		if err != nil || !entry.Type().IsRegular() {
			return err
		}
		info, err := entry.Info()
		if err == nil {
			size += info.Size()
		}
		return err
	})
	return file, size, err
}
