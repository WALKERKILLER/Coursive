package library

import (
	"context"
	"errors"
	"fmt"
	"os"
	"path"
	"regexp"
	"strings"
)

const coursewareLeasePath = ".courseware-parse.lock"

// The lock file stays in place so every process acquires the same lock.
// A nil file with no error means another parser or recovery holds it.
func acquireCoursewareLease(root *os.Root) (*os.File, error) {
	info, err := root.Lstat(coursewareLeasePath)
	if err == nil && !info.Mode().IsRegular() {
		return nil, ErrStudyInvalid
	}
	if err != nil && !errors.Is(err, os.ErrNotExist) {
		return nil, err
	}
	f, err := root.OpenFile(coursewareLeasePath, os.O_RDWR|os.O_CREATE, 0o600)
	if err != nil {
		return nil, err
	}
	locked, err := lockCoursewareLease(f)
	if !locked {
		f.Close()
		return nil, err
	}
	info, err = root.Lstat(coursewareLeasePath)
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

func parseStagePath(parent, id string) string {
	return path.Join(parent, ".parse-"+id+".tmp")
}

var parseStageID = regexp.MustCompile(`^[0-9]{8}-[0-9a-f]{12}$`)

// The journal owns only a reserved directory beside the original courseware.
func parseStageParent(j journal) (string, error) {
	parent := path.Dir(j.ParseStage)
	if !parseStageID.MatchString(j.Token) || parseStagePath(parent, j.Token) != j.ParseStage ||
		!strings.HasPrefix(parent, "courses/") || !strings.Contains(parent+"/", "/courseware/") {
		return "", fmt.Errorf("%w: invalid parse stage in journal %s", ErrStudyInvalid, j.Token)
	}
	return parent, nil
}

func (l *Library) discardParseStage(j journal) error {
	parent, err := parseStageParent(j)
	if err != nil {
		return err
	}
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return err
	}
	defer root.Close()
	if err := checkedStudyDir(root, parent, false); err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return nil
		}
		return err
	}
	info, err := root.Lstat(j.ParseStage)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return err
	}
	if !info.IsDir() {
		return ErrStudyInvalid
	}
	return root.RemoveAll(j.ParseStage)
}

// The initial read can predate a publisher's final journal update.
func (l *Library) recoverParseMirror(ctx context.Context, token string) error {
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return err
	}
	defer root.Close()
	lease, err := acquireCoursewareLease(root)
	if err != nil || lease == nil {
		return err
	}
	defer lease.Close()
	j, err := l.readMirrorJournal(token)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return err
	}
	return l.recoverMirror(ctx, j)
}
