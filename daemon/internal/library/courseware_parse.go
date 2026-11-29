package library

import (
	"context"
	"crypto/sha256"
	"errors"
	"fmt"
	"io"
	"os"
	"path"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/store"
)

type parsePublication struct {
	inputHash string
	staged    string
	keepStage bool
}

// CoursewareNeedingParse finds unparsed files, stale outputs and missing Markdown.
func (l *Library) CoursewareNeedingParse(ctx context.Context, lecture string) ([]store.Asset, error) {
	assets, err := l.Courseware(ctx, lecture)
	if err != nil {
		return nil, err
	}
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return nil, err
	}
	defer root.Close()
	var pending []store.Asset
	for _, a := range assets {
		f, _, err := CoursewareInfo(a).OpenParsedMarkdown(ctx, root, a.Path)
		switch {
		case err == nil:
			f.Close()
		case errors.Is(err, ErrCoursewareUnparsed), errors.Is(err, ErrCoursewareStale), errors.Is(err, os.ErrNotExist):
			pending = append(pending, a)
		default:
			return nil, err
		}
	}
	return pending, nil
}

// GenerateCourseware parses a private copy and attaches the resulting files to
// the registered courseware only while the original still matches that copy.
// changed reports a persisted success or failure that can refresh the lecture.
func (l *Library) GenerateCourseware(ctx context.Context, a store.Asset, limit int64, parse func(file, out string) (int, string, error)) (changed bool, err error) {
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return false, err
	}
	defer root.Close()
	original, err := courseFileOpen(root, a.Path)
	if err != nil {
		return false, err
	}
	defer original.Close()
	fi, err := original.Stat()
	if err != nil {
		return false, err
	}
	if limit <= 0 || fi.Size() > limit {
		return false, ErrStudyLimit
	}
	id := NewID()
	stage := path.Join(path.Dir(a.Path), ".parse-"+id+".tmp")
	if err := root.Mkdir(stage, 0o700); err != nil {
		return false, err
	}
	publication := parsePublication{staged: stage + "/output"}
	defer func() {
		if !publication.keepStage {
			root.RemoveAll(stage)
		}
	}()
	input := path.Join(stage, path.Base(a.Path))
	copyFile, err := root.OpenFile(input, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0o600)
	if err != nil {
		return false, err
	}
	h := sha256.New()
	n, err := io.Copy(io.MultiWriter(copyFile, h), io.LimitReader(courseFileReader{ctx: ctx, file: original}, limit+1))
	closeErr := copyFile.Close()
	original.Close()
	if err = errors.Join(err, closeErr); err != nil {
		return false, err
	}
	if n > limit {
		return false, ErrStudyLimit
	}
	if err := ctx.Err(); err != nil {
		return false, err
	}
	publication.inputHash = fmt.Sprintf("%x", h.Sum(nil))
	pages, mode, parseErr := parse(l.Abs(input), l.Abs(publication.staged))
	root.Remove(input)
	if err := ctx.Err(); err != nil {
		return false, err
	}
	at := time.Now().Unix()
	if parseErr != nil {
		// Keep a previously finished result available by its historical path.
		if previous := CoursewareInfo(a).Parse; previous != nil && previous.State == "done" {
			return false, parseErr
		}
		if err := l.SetParse(ctx, a, &ParseInfo{State: "failed", Mode: mode, Error: parseErr.Error(), At: at}); err != nil {
			return false, fmt.Errorf("保存解析状态失败，%w", errors.Join(parseErr, err))
		}
		return true, parseErr
	}

	f, err := courseFileOpen(root, publication.staged+"/full.md")
	if err != nil {
		return false, err
	}
	f.Close()
	info := &ParseInfo{State: "done", Pages: pages, Mode: mode, At: at, MD: path.Join(ParsedDir(a.Path), id, "full.md")}
	l.mirrorMu.Lock()
	defer l.mirrorMu.Unlock()
	if err := l.setParse(ctx, a, info, &publication); err != nil {
		return false, fmt.Errorf("保存解析状态失败，%w", err)
	}
	return true, nil
}
