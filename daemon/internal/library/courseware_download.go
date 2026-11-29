package library

import (
	"bytes"
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"os"
	"path"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/store"
)

type coursewareDestination struct {
	course  store.Course
	lecture store.Lecture
	path    string
	asset   *store.Asset
}

// DownloadCourseware reserves the actual destination while fetch transfers
// bytes. Fetch calls publish with either the closed part or a cached original.
func (l *Library) DownloadCourseware(ctx context.Context, lecture, name, displayName string, fetch func(dest string, publish func(ready string) error) error) error {
	planned, err := l.reserveCoursewareDownload(ctx, lecture, name)
	if err != nil {
		return err
	}
	defer func() {
		l.mirrorMu.Lock()
		defer l.mirrorMu.Unlock()
		delete(l.coursewareDownloads, planned.path)
	}()
	dest := l.Abs(planned.path)
	return fetch(dest, func(ready string) error {
		source := planned.path
		if ready == dest+".part" {
			source += ".part"
		} else if ready != dest {
			return ErrStudyInvalid
		}
		l.mirrorMu.Lock()
		defer l.mirrorMu.Unlock()
		if err := l.recoverMirrors(ctx); err != nil {
			return err
		}
		current, err := l.coursewareDownloadDestination(ctx, lecture, name)
		if err != nil {
			return err
		}
		if current.path != planned.path || current.lecture.ID != planned.lecture.ID ||
			(current.asset == nil) != (planned.asset == nil) ||
			(current.asset != nil && current.asset.CreatedAt != planned.asset.CreatedAt) {
			return fileChanged(planned.path)
		}
		return l.publishCoursewareDownload(ctx, current, source, displayName)
	})
}

func (l *Library) reserveCoursewareDownload(ctx context.Context, lecture, name string) (coursewareDestination, error) {
	l.mirrorMu.Lock()
	defer l.mirrorMu.Unlock()
	if err := l.recoverMirrors(ctx); err != nil {
		return coursewareDestination{}, err
	}
	if _, _, _, err := l.EnsureLecture(ctx, lecture); err != nil {
		return coursewareDestination{}, err
	}
	target, err := l.coursewareDownloadDestination(ctx, lecture, name)
	if err != nil {
		return target, err
	}
	if _, busy := l.coursewareDownloads[target.path]; busy {
		return target, fileChanged(target.path)
	}
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return target, err
	}
	defer root.Close()
	if err := checkedStudyDir(root, path.Dir(target.path), true); err != nil {
		return target, err
	}
	if l.coursewareDownloads == nil {
		l.coursewareDownloads = make(map[string]struct{})
	}
	l.coursewareDownloads[target.path] = struct{}{}
	return target, nil
}

func (l *Library) coursewareDownloadDestination(ctx context.Context, lecture, name string) (coursewareDestination, error) {
	var target coursewareDestination
	lec, err := l.Store.Lecture(ctx, lecture)
	if err != nil {
		return target, err
	}
	course, err := l.Store.Course(ctx, lec.CourseID)
	if err != nil {
		return target, err
	}
	rel := lec.Dir + "/courseware/" + name
	if name == "" || path.Base(name) != name || !hasCleanCoursePath(course, rel) {
		return target, ErrStudyInvalid
	}
	target = coursewareDestination{course: course, lecture: lec, path: rel}
	a, err := l.Store.CoursewareAt(ctx, lecture, rel)
	if err == nil {
		target.asset = &a
		return target, nil
	}
	if !errors.Is(err, sql.ErrNoRows) {
		return target, err
	}
	a, err = l.formerCourseware(ctx, rel)
	if errors.Is(err, sql.ErrNoRows) {
		return target, nil
	}
	if err != nil {
		return target, err
	}
	owner, err := l.Store.Lecture(ctx, a.LectureID)
	if err != nil {
		return target, err
	}
	if owner.CourseID != course.ID {
		return target, ErrStudyInvalid
	}
	target.lecture, target.path, target.asset = owner, a.Path, &a
	return target, nil
}

func (l *Library) publishCoursewareDownload(ctx context.Context, target coursewareDestination, ready, name string) error {
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return err
	}
	defer root.Close()
	f, err := courseFileOpen(root, ready)
	if err != nil {
		return err
	}
	info, err := f.Stat()
	f.Close()
	if err != nil {
		return err
	}
	if info.Size() == 0 {
		return fileProblem("下载的课件是空文件")
	}
	var after store.Asset
	if target.asset != nil {
		after = *target.asset
	} else {
		meta, err := json.Marshal(CoursewareMeta{Name: name})
		if err != nil {
			return err
		}
		after = store.Asset{LectureID: target.lecture.ID, Kind: "courseware", Path: target.path, CreatedAt: time.Now().Unix(), Meta: meta}
	}
	after.Bytes = info.Size()
	changes := []store.CourseAssetChange{{Before: target.asset, After: &after}}
	manifest, err := l.coursewareManifest(ctx, root, target.course, target.lecture, changes)
	if err != nil {
		return err
	}
	if ready == target.path && target.asset != nil && after.Bytes == target.asset.Bytes &&
		bytes.Equal(manifest.before, manifest.after) {
		return nil
	}
	mirror := l.beginMirror()
	err = l.Store.CommitCourseFiles(ctx, mirror.token(), changes, nil, func() error {
		if ready != target.path {
			existing, err := root.Lstat(target.path)
			switch {
			case err == nil:
				// Only replace an empty download left at the destination.
				if !existing.Mode().IsRegular() || existing.Size() != 0 {
					return fileChanged(target.path)
				}
				if err := mirror.replaceRooted(root, target.path, []byte{}, nil); err != nil {
					return err
				}
			case !errors.Is(err, os.ErrNotExist):
				return err
			}
			if err := mirror.move(root, ready, target.path); err != nil {
				return err
			}
		}
		return mirror.replaceRooted(root, manifest.path, manifest.before, manifest.after)
	})
	mirror.finish(ctx, err)
	return err
}
