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
			if err := l.exportSkillLecture(ctx, source, root, course, lec); err != nil {
				return n, fmt.Errorf("导出课次 %q: %w", lec.Title, err)
			}
			n++
		}
	}
	return n, nil
}

func (l *Library) exportSkillLecture(ctx context.Context, source *os.Root, target string, course store.Course, lec store.Lecture) error {
	raw := filepath.Join(target, "raw", Sanitize(course.Title, "课程"), l.lectureDirName(lec), "原始数据")
	tdir := filepath.Join(raw, "transcript")
	sdir := filepath.Join(raw, "slides")
	for _, dir := range []string{tdir, sdir} {
		if err := os.MkdirAll(dir, 0o755); err != nil {
			return err
		}
	}
	base := course.ID + "_" + lec.ID
	subtitle := filepath.Join(tdir, base+".srt")
	if err := exportSkillFile(ctx, source, path.Join(lec.Dir, transcriptSRT), subtitle); err != nil {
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
	transcript := filepath.Join(tdir, base+".txt")
	if err := filecommit.WriteFile(transcript, []byte(strings.TrimSpace(txt.String())+"\n"), 0o644); err != nil {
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
		dst := filepath.Join(sdir, name)
		if err := exportSkillFile(ctx, source, slide.Path, dst); err != nil {
			return err
		}
		items = append(items, map[string]any{"created_sec": slide.TSec, "image_url": slide.RemoteURL, "filename": name, "filepath": dst})
	}
	slideIndex := filepath.Join(sdir, "index.json")
	if err := writeJSON(slideIndex, map[string]any{"course_id": course.ID, "sub_id": lec.ID, "items": items}); err != nil {
		return err
	}

	artifacts := map[string]string{
		"transcript_txt": transcript, "subtitle_srt": subtitle,
		"slides_dir": sdir, "slide_index": slideIndex,
	}
	timeline := path.Join(lec.Dir, "timeline.txt")
	if _, err := source.Lstat(timeline); err == nil {
		dst := filepath.Join(raw, base+"_timeline.txt")
		if err := exportSkillFile(ctx, source, timeline, dst); err != nil {
			return err
		}
		artifacts["timeline_txt"] = dst
	} else if !errors.Is(err, os.ErrNotExist) {
		return err
	}
	assets, err := l.Courseware(ctx, lec.ID)
	if err != nil {
		return err
	}
	if len(assets) > 0 {
		materials := filepath.Join(raw, "materials")
		if err := exportSkillCourseware(ctx, source, target, materials, assets); err != nil {
			return err
		}
		artifacts["materials_dir"] = materials
	}
	return writeJSON(filepath.Join(raw, "manifest.json"), map[string]any{
		"course_id": course.ID, "sub_id": lec.ID, "course_title": course.Title, "session_title": lec.Title,
		"agent": "coursive", "agents": []string{"coursive"}, "base_name": base,
		"generated_at": time.Now().Format(time.RFC3339), "duration_seconds": lec.DurationS,
		"artifacts": artifacts,
	})
}

// Publish only after the link or streamed copy is complete. A failed refresh
// leaves the last export at its address.
func exportSkillFile(ctx context.Context, source *os.Root, from, to string) error {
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
	dest, err := os.OpenRoot(filepath.Dir(to))
	if err != nil {
		return err
	}
	defer dest.Close()
	name := filepath.Base(to)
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
	if err := os.Link(filepath.Join(source.Name(), filepath.FromSlash(from)), filepath.Join(dest.Name(), stage)); err == nil {
		defer dest.Remove(stage)
		staged, err := dest.Lstat(stage)
		if err != nil {
			return err
		}
		if !os.SameFile(info, staged) {
			return fileChanged(from)
		}
		return dest.Rename(stage, name)
	}
	return filecommit.Replace(dest, name, courseFileReader{ctx: ctx, file: in}, 0o644)
}

func exportSkillCourseware(ctx context.Context, source *os.Root, target, materials string, assets []store.Asset) error {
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
		if err := exportSkillFile(ctx, source, a.Path, filepath.Join(materials, name)); err != nil {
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
