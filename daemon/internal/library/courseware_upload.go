package library

import (
	"context"
	"crypto/sha256"
	"database/sql"
	"errors"
	"fmt"
	"github.com/walkerkiller/coursive/daemon/internal/vault"
	"io"
	"os"
	"path/filepath"
	"strings"

	"github.com/walkerkiller/coursive/daemon/internal/canvas"
	"github.com/walkerkiller/coursive/daemon/internal/store"
)

// ImportCourseware publishes one upload with the lecture's index and manifest.
func (l *Library) ImportCourseware(ctx context.Context, lectureID, name string, r io.Reader, limit int64) (_ store.Asset, err error) {
	ext := strings.ToLower(filepath.Ext(name))
	if !CoursewareExts[ext] {
		return store.Asset{}, fmt.Errorf("不支持的文件类型 %s（支持 PDF、PPT、Word、Excel 和图片）", ext)
	}
	if limit <= 0 {
		return store.Asset{}, ErrStudyLimit
	}
	l.commits.Lock()
	defer l.commits.Unlock()
	if err := l.recoverMirrors(ctx); err != nil {
		return store.Asset{}, err
	}
	course, lec, dir, err := l.ensureLectureLocked(ctx, lectureID)
	if err != nil {
		return store.Asset{}, err
	}
	parent := dir + "/courseware"
	if !hasCleanCoursePath(course, parent) {
		return store.Asset{}, ErrStudyInvalid
	}
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return store.Asset{}, err
	}
	defer root.Close()
	if err := canvas.CheckedStudyDir(root, parent, true); err != nil {
		return store.Asset{}, err
	}
	stem := Sanitize(strings.TrimSuffix(filepath.Base(name), filepath.Ext(name)), "课件")
	mirror, lease, err := l.beginCoursewareStage(ctx, root, parent, uploadCoursewareStage)
	if err != nil {
		return store.Asset{}, err
	}
	defer lease.Close()
	defer func() { mirror.finish(ctx, err) }()

	ready := mirror.j.CoursewareStage + "/output"
	f, err := vault.At(root).OpenFile(ready, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0o644)
	if err != nil {
		return store.Asset{}, err
	}
	h := sha256.New()
	var n int64
	err = l.commits.Outside(func() error {
		var err error
		n, err = io.Copy(io.MultiWriter(f, h), io.LimitReader(r, limit+1))
		if err == nil {
			switch {
			case n > limit:
				err = fmt.Errorf("文件超过 %d MB", limit>>20)
			case n == 0:
				err = errors.New("文件是空的")
			default:
				err = ctx.Err()
			}
		}
		if err == nil {
			err = f.Sync()
		}
		return errors.Join(err, f.Close())
	})
	if err != nil {
		return store.Asset{}, err
	}
	current, e := l.Store.Lecture(ctx, lectureID)
	if e != nil {
		return store.Asset{}, e
	}
	if current.Dir != dir || current.CourseID != course.ID {
		return store.Asset{}, ErrStudyConflict
	}
	rel, err := l.coursewareUploadPath(ctx, root, lectureID, parent, stem, ext)
	if err != nil {
		return store.Asset{}, err
	}
	fingerprint := fmt.Sprintf("%x", h.Sum(nil))
	target := coursewareDestination{course: course, lecture: lec, path: rel}
	return l.publishCoursewareOriginal(ctx, root, mirror, target, ready, CoursewareMeta{Name: filepath.Base(name), Uploaded: true}, &fingerprint)
}

func (l *Library) coursewareUploadPath(ctx context.Context, root *os.Root, lecture, parent, stem, ext string) (string, error) {
	rel := parent + "/" + stem + ext
	for number := 2; ; number++ {
		reserved, err := l.coursewareUploadPathReserved(ctx, root, lecture, rel)
		if err != nil || !reserved {
			return rel, err
		}
		rel = fmt.Sprintf("%s/%s (%d)%s", parent, stem, number, ext)
	}
}

func (l *Library) coursewareUploadPathReserved(ctx context.Context, root *os.Root, lecture, rel string) (bool, error) {
	if _, busy := l.artifactDownloads[rel]; busy {
		return true, nil
	}
	for _, file := range []string{rel, ParsedDir(rel)} {
		if _, err := root.Lstat(file); !os.IsNotExist(err) {
			return err == nil, err
		}
	}
	if _, err := l.Store.CoursewareAt(ctx, lecture, rel); !errors.Is(err, sql.ErrNoRows) {
		return err == nil, err
	}
	_, err := l.Store.CoursewareAlias(ctx, rel)
	if errors.Is(err, sql.ErrNoRows) {
		return false, nil
	}
	return err == nil, err
}
