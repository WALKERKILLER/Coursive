package library

import (
	"context"
	"crypto/rand"
	"errors"
	"fmt"
	"os"
	"path"
	"path/filepath"
	"strings"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/filecommit"
	"github.com/walkerkiller/coursive/daemon/internal/store"
)

// ExportSkill mirrors lectures into the course-notes workspace layout.
// Same-volume originals can be hard-linked without making a second copy.
func (l *Library) ExportSkill(ctx context.Context, root string) (int, error) {
	courses, err := l.Store.Courses(ctx)
	if err != nil {
		return 0, err
	}
	source, err := os.OpenRoot(l.Root)
	if err != nil {
		return 0, err
	}
	defer source.Close()
	var target *os.Root
	n := 0
	for _, course := range courses {
		lectures, err := l.Store.Lectures(ctx, course.ID)
		if err != nil {
			return n, err
		}
		for _, lec := range lectures {
			if lec.Dir == "" || lec.Segments == 0 {
				continue
			}
			if target == nil {
				if err := os.MkdirAll(root, 0o755); err != nil {
					return n, err
				}
				target, err = os.OpenRoot(root)
				if err != nil {
					return n, err
				}
				defer target.Close()
			}
			if err := l.exportSkillLecture(ctx, source, target, course, lec); err != nil {
				return n, fmt.Errorf("导出课次 %q: %w", lec.Title, err)
			}
			n++
		}
	}
	return n, nil
}

func (l *Library) exportSkillLecture(ctx context.Context, source, target *os.Root, course store.Course, lec store.Lecture) error {
	rel := path.Join("raw", Sanitize(course.Title, "课程"), l.lectureDirName(lec), "原始数据")
	raw, err := openExportPath(target, rel)
	if err != nil {
		return err
	}
	defer raw.Close()
	tdir, err := openExportPath(raw, "transcript")
	if err != nil {
		return err
	}
	defer tdir.Close()
	sdir, err := openExportPath(raw, "slides")
	if err != nil {
		return err
	}
	defer sdir.Close()

	rawPath := filepath.Join(target.Name(), filepath.FromSlash(rel))
	transcriptPath, slidesPath := filepath.Join(rawPath, "transcript"), filepath.Join(rawPath, "slides")
	base := course.ID + "_" + lec.ID
	subtitle := base + ".srt"
	if err := exportSkillFile(ctx, source, tdir, path.Join(lec.Dir, transcriptSRT), subtitle); err != nil {
		return err
	}
	segments, err := l.Store.Segments(ctx, lec.ID, 0, 0)
	if err != nil {
		return err
	}
	var txt strings.Builder
	for _, segment := range segments {
		txt.WriteString(segment.Text + " ")
	}
	transcript := base + ".txt"
	if err := filecommit.Replace(tdir, transcript, strings.NewReader(strings.TrimSpace(txt.String())+"\n"), 0o644); err != nil {
		return err
	}

	slides, err := l.Store.Slides(ctx, lec.ID)
	if err != nil {
		return err
	}
	var items []map[string]any
	for _, slide := range slides {
		if slide.Path == "" {
			continue
		}
		name := path.Base(slide.Path)
		dst := filepath.Join(slidesPath, name)
		if err := exportSkillFile(ctx, source, sdir, slide.Path, name); err != nil {
			return err
		}
		items = append(items, map[string]any{"created_sec": slide.TSec, "image_url": slide.RemoteURL, "filename": name, "filepath": dst})
	}
	const slideIndex = "index.json"
	if err := writeRootedJSON(sdir, slideIndex, map[string]any{"course_id": course.ID, "sub_id": lec.ID, "items": items}); err != nil {
		return err
	}

	artifacts := map[string]string{
		"transcript_txt": filepath.Join(transcriptPath, transcript), "subtitle_srt": filepath.Join(transcriptPath, subtitle),
		"slides_dir": slidesPath, "slide_index": filepath.Join(slidesPath, slideIndex),
	}
	timeline := path.Join(lec.Dir, "timeline.txt")
	if _, err := source.Lstat(timeline); err == nil {
		dst := base + "_timeline.txt"
		if err := exportSkillFile(ctx, source, raw, timeline, dst); err != nil {
			return err
		}
		artifacts["timeline_txt"] = filepath.Join(rawPath, dst)
	} else if !errors.Is(err, os.ErrNotExist) {
		return err
	}
	assets, err := l.Courseware(ctx, lec.ID)
	if err != nil {
		return err
	}
	if len(assets) > 0 {
		if err := exportSkillCourseware(ctx, source, raw, assets); err != nil {
			return err
		}
		artifacts["materials_dir"] = filepath.Join(rawPath, "materials")
	}
	return writeRootedJSON(raw, "manifest.json", map[string]any{
		"course_id": course.ID, "sub_id": lec.ID, "course_title": course.Title, "session_title": lec.Title,
		"agent": "coursive", "agents": []string{"coursive"}, "base_name": base,
		"generated_at": time.Now().Format(time.RFC3339), "duration_seconds": lec.DurationS,
		"artifacts": artifacts,
	})
}

// Publish only after the link or streamed copy is complete. A failed refresh
// leaves the last export at its address.
func exportSkillFile(ctx context.Context, source, dest *os.Root, from, name string) error {
	if err := ctx.Err(); err != nil {
		return err
	}
	in, err := courseFileOpen(source, from)
	if err != nil {
		return err
	}
	defer in.Close()
	info, err := in.Stat()
	if err != nil {
		return err
	}
	if current, err := dest.Lstat(name); err == nil {
		if !current.Mode().IsRegular() {
			return fmt.Errorf("%w: 导出路径已被占用 %q", ErrStudyConflict, name)
		}
		if os.SameFile(current, info) {
			return nil
		}
	} else if !errors.Is(err, os.ErrNotExist) {
		return err
	}

	stage := ".skill-export-" + rand.Text() + ".tmp"
	if err := filecommit.LinkNew(source, from, dest, stage); err == nil {
		defer dest.Remove(stage)
		staged, err := dest.Lstat(stage)
		if err != nil {
			return err
		}
		if !os.SameFile(info, staged) {
			return fileChanged(from)
		}
		return dest.Rename(stage, name)
	} else if !errors.Is(err, errors.ErrUnsupported) {
		return err
	}
	return filecommit.Replace(dest, name, courseFileReader{ctx: ctx, file: in}, 0o644)
}

func exportSkillCourseware(ctx context.Context, source, raw *os.Root, assets []store.Asset) error {
	dir, err := openExportPath(raw, "materials")
	if err != nil {
		return err
	}
	defer dir.Close()
	for _, a := range assets {
		name := path.Base(a.Path)
		if err := exportSkillMarkdown(ctx, source, dir, a, name+".md"); err != nil {
			return err
		}
		if err := exportSkillFile(ctx, source, dir, a.Path, name); err != nil {
			return err
		}
	}
	return nil
}

func exportSkillMarkdown(ctx context.Context, source, dest *os.Root, asset store.Asset, name string) error {
	if err := ctx.Err(); err != nil {
		return err
	}
	meta := CoursewareInfo(asset)
	f, _, parseErr := meta.OpenParsedMarkdown(ctx, source, asset.Path)
	if errors.Is(parseErr, ErrCoursewareUnparsed) || errors.Is(parseErr, ErrCoursewareUnverified) {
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
