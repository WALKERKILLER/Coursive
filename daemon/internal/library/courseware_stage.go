package library

import (
	"context"
	"errors"
	"fmt"
	"os"
	"path"
	"regexp"
	"strings"

	"github.com/walkerkiller/coursive/daemon/internal/canvasfiles"
)

type coursewareStageKind string

const (
	parseCoursewareStage  coursewareStageKind = "parse"
	uploadCoursewareStage coursewareStageKind = "upload"
	removeArtifactStage   coursewareStageKind = "remove"
)

var coursewareStageKinds = [...]coursewareStageKind{parseCoursewareStage, uploadCoursewareStage, removeArtifactStage}

// The lock file stays in place so every process acquires the same lock.
// A nil file with no error means a worker or recovery holds it.
func acquireCoursewareLease(root *os.Root, kind coursewareStageKind) (*os.File, error) {
	leasePath := ".courseware-" + string(kind) + ".lock"
	info, err := root.Lstat(leasePath)
	if err == nil && !info.Mode().IsRegular() {
		return nil, ErrStudyInvalid
	}
	if err != nil && !errors.Is(err, os.ErrNotExist) {
		return nil, err
	}
	f, err := root.OpenFile(leasePath, os.O_RDWR|os.O_CREATE, 0o600)
	if err != nil {
		return nil, err
	}
	locked, err := lockCoursewareLease(f)
	if !locked {
		f.Close()
		return nil, err
	}
	info, err = root.Lstat(leasePath)
	if err == nil {
		var held os.FileInfo
		held, err = f.Stat()
		if err == nil && (!info.Mode().IsRegular() || !os.SameFile(info, held)) {
			err = ErrStudyConflict
		}
	}
	if err != nil {
		f.Close()
		return nil, err
	}
	return f, nil
}

func (kind coursewareStageKind) stagePath(parent, id string) string {
	return path.Join(parent, "."+string(kind)+"-"+id+".tmp")
}

// Keep the existing courseware_stage wire field for journals from older builds.
// Only removal can reserve scratch directly inside a lecture directory.
func coursewareStageFor(j journal) (coursewareStageKind, error) {
	parent := path.Dir(j.CoursewareStage)
	if coursewareStageID.MatchString(j.Token) && strings.HasPrefix(parent, "courses/") {
		for _, kind := range coursewareStageKinds {
			courseware := strings.Contains(parent+"/", "/courseware/")
			lectureRemoval := kind == removeArtifactStage && strings.Count(parent, "/") == 2 && canvasfiles.PortablePath(parent)
			if (courseware || lectureRemoval) && kind.stagePath(parent, j.Token) == j.CoursewareStage {
				return kind, nil
			}
		}
	}
	return "", fmt.Errorf("%w: invalid artifact stage in journal %s", ErrStudyInvalid, j.Token)
}

var coursewareStageID = regexp.MustCompile(`^[0-9]{8}-[0-9a-f]{12}$`)

// beginCoursewareStage reserves scratch before any payload is written. The
// caller holds mirrorMu and keeps the returned lease through settlement.
func (l *Library) beginCoursewareStage(ctx context.Context, root *os.Root, parent string, kind coursewareStageKind) (*mirrorTx, *os.File, error) {
	lease, err := acquireCoursewareLease(root, kind)
	if err != nil {
		return nil, nil, err
	}
	if lease == nil {
		return nil, nil, fmt.Errorf("%w：另一项课件操作正在进行，请稍后重试", ErrStudyConflict)
	}
	mirror := l.beginMirror()
	mirror.j.CoursewareStage = kind.stagePath(parent, mirror.token())
	_, err = coursewareStageFor(mirror.j)
	if err == nil {
		err = vacantCoursePath(root, mirror.j.CoursewareStage)
	}
	if err == nil {
		err = mirror.save()
	}
	if err != nil {
		lease.Close()
		return nil, nil, err
	}
	if err := root.Mkdir(mirror.j.CoursewareStage, 0o700); err != nil {
		err = errors.Join(err, l.dropJournal(context.WithoutCancel(ctx), mirror.token()))
		lease.Close()
		return nil, nil, err
	}
	return mirror, lease, nil
}

func (l *Library) discardCoursewareStage(stage string) error {
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return err
	}
	defer root.Close()
	if err := checkedStudyDir(root, path.Dir(stage), false); err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return nil
		}
		return err
	}
	info, err := root.Lstat(stage)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return err
	}
	if !info.IsDir() {
		return ErrStudyInvalid
	}
	return root.RemoveAll(stage)
}

// The initial read can predate a publisher's final journal update.
func (l *Library) recoverCoursewareMirror(ctx context.Context, discovered journal) error {
	kind, err := coursewareStageFor(discovered)
	if err != nil {
		return err
	}
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return err
	}
	defer root.Close()
	lease, err := acquireCoursewareLease(root, kind)
	if err != nil || lease == nil {
		return err
	}
	defer lease.Close()
	j, err := l.readMirrorJournal(discovered.Token)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return err
	}
	if j.CoursewareStage != discovered.CoursewareStage {
		return ErrStudyConflict
	}
	return l.recoverMirror(ctx, j)
}
