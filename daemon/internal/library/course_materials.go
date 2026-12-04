package library

import (
	"context"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path"
	"strings"

	"github.com/walkerkiller/coursive/daemon/internal/filecommit"
	"github.com/walkerkiller/coursive/daemon/internal/store"
)

type materialReceipt struct {
	Digest      string `json:"sha256"`
	Size        int64  `json:"size"`
	Modified    int64  `json:"modified_ns"`
	Destination string `json:"destination"`
}

func childMaterialDirectory(root *os.Root, name string) (*os.Root, error) {
	if err := root.Mkdir(name, 0700); err != nil && !errors.Is(err, os.ErrExist) {
		return nil, err
	}
	return openMaterialDirectory(root, name)
}

func recordMaterialReceipt(dir *os.Root, name string, r materialReceipt) error {
	b, err := json.Marshal(r)
	if err != nil {
		return err
	}
	return filecommit.PrivateBytes(dir, name, b)
}

func folderForSchoolFile(name string) string {
	category := catalogCategory(name, name, false)
	lower := strings.ToLower(name)
	switch {
	case category == "video":
		return "录像"
	case category == "lab" || category == "homework" || strings.Contains(lower, "考试") || strings.Contains(lower, "exam"):
		return "作业与考试"
	default:
		return "课件"
	}
}

func schoolMaterialName(lecture store.Lecture, asset store.Asset) string {
	if asset.Kind == "video" {
		return Sanitize(lecture.Title, "录像") + path.Ext(asset.Path)
	}
	return path.Base(asset.Path)
}

// Publish only an indexed course download. The receipt belongs to the source
// revision. Moving or editing its public copy never changes this record.
func (l *Library) publishNewCourseMaterial(ctx context.Context, courseID, source, label, category string) error {
	l.materialMu.Lock()
	defer l.materialMu.Unlock()
	return l.publishCourseMaterial(ctx, courseID, source, label, category, true)
}

func (l *Library) publishCourseMaterial(ctx context.Context, courseID, source, label, category string, fresh bool) error {
	if !validMaterialPath(label, false) || path.Base(label) != label {
		return ErrStudyInvalid
	}
	if category != "录像" && category != "课件" && category != "作业与考试" {
		return ErrStudyInvalid
	}
	c, err := l.Store.Course(ctx, courseID)
	if err != nil {
		return err
	}
	inner, ok := strings.CutPrefix(source, c.Dir+"/")
	if !strings.HasPrefix(c.Dir, "courses/") || !validMaterialPath(c.Dir, false) || !ok ||
		!validMaterialPath(inner, false) || strings.HasPrefix(inner, "materials/") {
		return ErrStudyInvalid
	}
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return err
	}
	defer root.Close()
	course, err := openMaterialDirectory(root, c.Dir)
	if err != nil {
		return err
	}
	defer course.Close()
	original, err := openRegularPath(course, inner)
	if err != nil {
		return err
	}
	defer original.Close()
	info, err := original.Stat()
	if err != nil {
		return err
	}
	state, err := childMaterialDirectory(course, "canvas-material-receipts")
	if err != nil {
		return err
	}
	defer state.Close()
	key := studyHash(inner)
	var completed materialReceipt
	err = readMaterialReceipt(state, key+".json", &completed)
	if !fresh && err == nil && completed.Size == info.Size() && completed.Modified == info.ModTime().UnixNano() {
		return nil
	}
	if err != nil && !errors.Is(err, os.ErrNotExist) {
		return err
	}
	// Stage bytes and their intent on the same volume. After the exclusive
	// rename, a missing stage means publication succeeded even if a user has
	// already moved the public file.
	work, err := childMaterialDirectory(state, ".pending")
	if err != nil {
		return err
	}
	defer work.Close()
	stage, journal := key+".stage", key+".json"
	var pending materialReceipt
	if err := readMaterialReceipt(work, journal, &pending); err == nil {
		if !validMaterialPath(pending.Destination, false) || path.Dir(pending.Destination) != category {
			return ErrStudyInvalid
		}
		if _, err := work.Lstat(stage); errors.Is(err, os.ErrNotExist) {
			if err = recordMaterialReceipt(state, key+".json", pending); err != nil {
				return err
			}
			if err = work.Remove(journal); err != nil {
				return err
			}
			completed = pending
			if !fresh && pending.Size == info.Size() && pending.Modified == info.ModTime().UnixNano() {
				return nil
			}
		} else if err != nil {
			return err
		}
	} else if !errors.Is(err, os.ErrNotExist) {
		return err
	}
	// A stage which still exists has never been published. It may belong to
	// an older interrupted source version.
	for _, n := range []string{journal, stage} {
		if err := work.Remove(n); err != nil && !errors.Is(err, os.ErrNotExist) {
			return err
		}
	}
	digest := sha256.New()
	if _, err := io.Copy(digest, localUploadReader{ctx, io.NewSectionReader(original, 0, info.Size())}); err != nil {
		return err
	}
	hash := fmt.Sprintf("%x", digest.Sum(nil))
	after, err := original.Stat()
	if err != nil || after.Size() != info.Size() || !after.ModTime().Equal(info.ModTime()) {
		return ErrStudyConflict
	}
	if hash == completed.Digest {
		completed.Modified = info.ModTime().UnixNano()
		return recordMaterialReceipt(state, key+".json", completed)
	}
	l.studyMu.Lock()
	if _, err = course.Lstat("materials"); errors.Is(err, os.ErrNotExist) {
		err = initializeMaterialFolder(course, true)
	}
	l.studyMu.Unlock()
	if err != nil {
		return err
	}
	folder, err := openMaterialDirectory(course, "materials")
	if err != nil {
		return err
	}
	defer folder.Close()
	dest, err := childMaterialDirectory(folder, category)
	if err != nil {
		return err
	}
	defer dest.Close()
	if err = copyMaterialSnapshot(ctx, original, work, stage); err != nil {
		return err
	}
	after, err = original.Stat()
	if err != nil || after.Size() != info.Size() || !after.ModTime().Equal(info.ModTime()) {
		return ErrStudyConflict
	}
	if err := syncDir(work.Name()); err != nil {
		return err
	}
	for index := 1; ; index++ {
		if err := ctx.Err(); err != nil {
			return err
		}
		name := label
		if index > 1 {
			ext := path.Ext(label)
			name = fmt.Sprintf("%s (%d)%s", strings.TrimSuffix(label, ext), index, ext)
		}
		pending = materialReceipt{Digest: hash, Size: info.Size(), Modified: info.ModTime().UnixNano(), Destination: category + "/" + name}
		if err = recordMaterialReceipt(work, journal, pending); err != nil {
			return err
		}
		if err := syncDir(work.Name()); err != nil {
			return err
		}
		err = moveMaterialEntry(work, stage, dest, name)
		if errors.Is(err, os.ErrExist) {
			continue
		}
		if err != nil {
			return err
		}
		if err := syncDir(dest.Name()); err != nil {
			return err
		}
		if err = recordMaterialReceipt(state, key+".json", pending); err != nil {
			return err
		}
		if err := syncDir(state.Name()); err != nil {
			return err
		}
		return work.Remove(journal)
	}
}

// Enroll legacy files only on the first explicit opening of a course folder.
// Later downloads publish individually. Regular drawing and saves never wait
// for copying or for the catalog walk.
func (l *Library) RefreshCourseMaterials(ctx context.Context, id string) error {
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return err
	}
	l.studyMu.Lock()
	ref, err := l.materialOwner(ctx, root, id)
	l.studyMu.Unlock()
	root.Close()
	if err != nil {
		return err
	}
	course := ref.course
	if course == "" {
		return nil
	}
	l.materialMu.Lock()
	defer l.materialMu.Unlock()
	if l.enrolledCourses[course] {
		return nil
	}
	c, err := l.Store.Course(ctx, course)
	if err != nil {
		return err
	}
	if c.Dir != "" && (!strings.HasPrefix(c.Dir, "courses/") || !validMaterialPath(c.Dir, false)) {
		return ErrStudyInvalid
	}
	lectures, err := l.Store.Lectures(ctx, course)
	if err != nil {
		return err
	}
	for _, lec := range lectures {
		assets, err := l.Store.Assets(ctx, lec.ID)
		if err != nil {
			return err
		}
		for _, a := range assets {
			if a.Kind != "video" && a.Kind != "courseware" || lec.Dir == "" || !strings.HasPrefix(a.Path, lec.Dir+"/") {
				continue
			}
			inner := strings.TrimPrefix(a.Path, lec.Dir+"/")
			if !validMaterialPath(inner, false) || (a.Kind == "video" && (path.Base(inner) != inner || folderForSchoolFile(inner) != "录像")) ||
				(a.Kind == "courseware" && path.Dir(inner) != "courseware") {
				continue
			}
			label := schoolMaterialName(lec, a)
			category := folderForSchoolFile(label)
			if a.Kind == "video" {
				category = "录像"
			}
			err = l.publishCourseMaterial(ctx, course, a.Path, label, category, false)
			if err != nil && !errors.Is(err, os.ErrNotExist) && !errors.Is(err, ErrStudyInvalid) {
				return err
			}
		}
	}
	if c.Dir != "" {
		root, err := os.OpenRoot(l.Root)
		if err != nil {
			return err
		}
		defer root.Close()
		dir, err := openMaterialDirectory(root, c.Dir+"/学习平台")
		if err == nil {
			defer dir.Close()
			f, err := dir.Open(".")
			if err != nil {
				return err
			}
			names, err := f.ReadDir(-1)
			f.Close()
			if err != nil {
				return err
			}
			for _, e := range names {
				if !e.Type().IsRegular() || !validMaterialPath(e.Name(), false) {
					continue
				}
				err = l.publishCourseMaterial(ctx, course, c.Dir+"/学习平台/"+e.Name(), e.Name(), folderForSchoolFile(e.Name()), false)
				if err != nil && !errors.Is(err, os.ErrNotExist) {
					return err
				}
			}
		} else if !errors.Is(err, os.ErrNotExist) && !errors.Is(err, ErrStudyInvalid) {
			return err
		}
	}
	if l.enrolledCourses == nil {
		l.enrolledCourses = make(map[string]bool)
	}
	l.enrolledCourses[course] = true
	return nil
}

func (l *Library) PublishDownloadedMaterial(ctx context.Context, lecture, source string, video bool) error {
	lec, err := l.Store.Lecture(ctx, lecture)
	if err != nil {
		return err
	}
	if lec.Dir == "" || !strings.HasPrefix(source, lec.Dir+"/") {
		return ErrStudyInvalid
	}
	name := path.Base(source)
	category := folderForSchoolFile(name)
	if video {
		name = Sanitize(lec.Title, "录像") + path.Ext(source)
		category = "录像"
	}
	return l.publishNewCourseMaterial(ctx, lec.CourseID, source, name, category)
}

func (l *Library) PublishPlatformMaterial(ctx context.Context, course, source string) error {
	name := path.Base(source)
	return l.publishNewCourseMaterial(ctx, course, source, name, folderForSchoolFile(name))
}

func readMaterialReceipt(root *os.Root, name string, dest any) error {
	file, err := openRootedRegularFile(root, name)
	if err != nil {
		return err
	}
	defer file.Close()
	data, err := io.ReadAll(io.LimitReader(file, (1<<20)+1))
	if err != nil {
		return err
	}
	if len(data) > 1<<20 {
		return ErrStudyLimit
	}
	return json.Unmarshal(data, dest)
}
