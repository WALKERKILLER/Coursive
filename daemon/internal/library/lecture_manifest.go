package library

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"os"
	"path"
	"slices"
	"strings"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/canvasfiles"
	"github.com/walkerkiller/coursive/daemon/internal/filecommit"
	"github.com/walkerkiller/coursive/daemon/internal/store"
)

const lectureManifestSchema = "coursive/lecture@1"
const lectureManifestByteLimit = 32 << 20

type lectureManifest struct {
	Schema      string                `json:"schema"`
	ID          string                `json:"id"`
	CourseID    string                `json:"course_id"`
	CourseTitle string                `json:"course_title"`
	Title       string                `json:"title"`
	Date        string                `json:"date"`
	BeginAt     string                `json:"begin_at"`
	EndAt       string                `json:"end_at"`
	Lecturer    string                `json:"lecturer"`
	Room        string                `json:"room"`
	DurationS   int64                 `json:"duration_seconds"`
	Source      string                `json:"source,omitempty"`
	URL         string                `json:"source_url"`
	Files       []lectureManifestFile `json:"files"`
	Notes       []string              `json:"notes"`
	Timeline    *string               `json:"timeline,omitempty"`
	UpdatedAt   string                `json:"updated_at"`
}

type lectureManifestFile struct {
	Kind  string          `json:"kind"`
	Path  string          `json:"path"`
	Bytes int64           `json:"bytes"`
	Meta  json.RawMessage `json:"meta"`
}

func lectureManifestFiles(dir string, assets []store.Asset) []lectureManifestFile {
	files := make([]lectureManifestFile, 0, len(assets))
	for _, a := range assets {
		files = append(files, lectureManifestFileForAsset(dir, a))
	}
	return files
}

func lectureManifestFileForAsset(dir string, a store.Asset) lectureManifestFile {
	return lectureManifestFile{Kind: a.Kind, Path: strings.TrimPrefix(a.Path, dir+"/"), Bytes: a.Bytes, Meta: a.Meta}
}

func newLectureManifest(course store.Course, lec store.Lecture, assets []store.Asset) lectureManifest {
	return lectureManifest{
		Schema: lectureManifestSchema, ID: lec.ID, CourseID: lec.CourseID, CourseTitle: course.Title,
		Title: lec.Title, Date: lec.Date, BeginAt: unixISO(lec.BeginAt), EndAt: unixISO(lec.EndAt),
		Lecturer: lec.Lecturer, Room: lec.Room, DurationS: lec.DurationS, URL: lec.URL,
		Files: lectureManifestFiles(lec.Dir, assets), Notes: []string{}, UpdatedAt: time.Now().Format(time.RFC3339),
	}
}

func (l *Library) indexedLectureManifest(ctx context.Context, root *os.Root, course store.Course, lec store.Lecture, assets []store.Asset) (lectureManifest, error) {
	manifest := newLectureManifest(course, lec, assets)
	notes, err := l.Store.Notes(ctx, "", lec.ID)
	if err != nil {
		return manifest, err
	}
	for _, n := range notes {
		manifest.Notes = append(manifest.Notes, strings.TrimPrefix(n.Path, lec.Dir+"/"))
	}
	if _, err := root.Stat(lec.Dir + "/" + timelineFilename); err == nil {
		timeline := timelineFilename
		manifest.Timeline = &timeline
	} else if !errors.Is(err, os.ErrNotExist) {
		return manifest, err
	}
	return manifest, nil
}

func (l *Library) lectureManifestSnapshot(ctx context.Context, root *os.Root, lec store.Lecture) (lectureManifest, error) {
	course, err := l.Store.Course(ctx, lec.CourseID)
	if err != nil {
		return lectureManifest{}, err
	}
	assets, err := l.Store.Assets(ctx, lec.ID)
	if err != nil {
		return lectureManifest{}, err
	}
	return l.indexedLectureManifest(ctx, root, course, lec, assets)
}

func encodeLectureManifest(manifest any) ([]byte, error) {
	data, err := json.MarshalIndent(manifest, "", "  ")
	if err != nil {
		return nil, err
	}
	if len(data) >= lectureManifestByteLimit {
		return nil, ErrStudyLimit
	}
	return append(data, '\n'), nil
}

func readLibraryManifest(ctx context.Context, root *os.Root, rel string, view any) ([]byte, error) {
	if err := checkedLibraryDir(root, path.Dir(rel), false); err != nil {
		return nil, err
	}
	f, err := openCheckedLibraryFile(root, rel)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	before, err := f.Stat()
	if err != nil {
		return nil, err
	}
	raw, err := readMaterialBytes(ctx, f, lectureManifestByteLimit)
	if err != nil {
		return nil, err
	}
	current, err := root.Lstat(rel)
	if err != nil || !os.SameFile(before, current) || before.Size() != current.Size() || !before.ModTime().Equal(current.ModTime()) {
		return nil, fileChanged(rel)
	}
	if err := json.Unmarshal(raw, view); err != nil {
		return nil, ErrStudyInvalid
	}
	return raw, nil
}

func readLectureManifestFields(ctx context.Context, root *os.Root, lec store.Lecture) (map[string]json.RawMessage, []byte, error) {
	rel := lec.Dir + "/lecture.json"
	if !isStudyDir(path.Dir(rel)) {
		return nil, nil, ErrStudyInvalid
	}
	var fields map[string]json.RawMessage
	raw, err := readLibraryManifest(ctx, root, rel, &fields)
	if err != nil {
		return nil, nil, err
	}
	var id, courseID string
	if json.Unmarshal(fields["id"], &id) != nil ||
		json.Unmarshal(fields["course_id"], &courseID) != nil || id != lec.ID || courseID != lec.CourseID {
		return nil, nil, ErrStudyInvalid
	}
	return fields, raw, nil
}

// A missing manifest's first image also belongs to the pending transaction.
func (l *Library) lectureAssetManifest(ctx context.Context, root *os.Root, course store.Course, lec store.Lecture, changes []store.CourseAssetChange, create bool) (courseFileManifest, error) {
	result := courseFileManifest{path: lec.Dir + "/lecture.json"}
	fields, raw, err := readLectureManifestFields(ctx, root, lec)
	if err != nil && !(create && errors.Is(err, os.ErrNotExist)) {
		return result, err
	}
	result.before = raw
	if fields == nil {
		indexed, err := l.Store.Assets(ctx, lec.ID)
		if err != nil {
			return result, err
		}
		manifest, err := l.indexedLectureManifest(ctx, root, course, lec, indexed)
		if err != nil {
			return result, err
		}
		snapshot, err := json.Marshal(manifest)
		if err != nil {
			return result, err
		}
		if err := json.Unmarshal(snapshot, &fields); err != nil {
			return result, err
		}
	}
	var files []json.RawMessage
	if raw, ok := fields["files"]; ok && json.Unmarshal(raw, &files) != nil {
		return result, ErrStudyInvalid
	}
	if files == nil {
		// Legacy manifests without a file list have no independent declarations.
		indexed, err := l.Store.Assets(ctx, lec.ID)
		if err != nil {
			return result, err
		}
		files = make([]json.RawMessage, 0, len(indexed))
		for _, asset := range indexed {
			raw, err := json.Marshal(lectureManifestFileForAsset(lec.Dir, asset))
			if err != nil {
				return result, err
			}
			files = append(files, raw)
		}
	}
	files, err = applyLectureAssetChanges(lec, files, changes)
	if err != nil {
		return result, err
	}
	for _, change := range changes {
		if a := change.After; a != nil && a.LectureID == lec.ID && a.Kind == "video" && lec.DurationS > 0 {
			fields["duration_seconds"], _ = json.Marshal(lec.DurationS)
			break
		}
	}
	fields["files"], err = json.Marshal(files)
	if err != nil {
		return result, err
	}
	result.after, err = encodeLectureManifest(fields)
	return result, err
}

func (l *Library) lectureTimelineManifest(ctx context.Context, root *os.Root, lec store.Lecture, timeline string) (courseFileManifest, error) {
	result := courseFileManifest{path: lec.Dir + "/lecture.json"}
	fields, raw, err := readLectureManifestFields(ctx, root, lec)
	if errors.Is(err, os.ErrNotExist) {
		manifest, err := l.lectureManifestSnapshot(ctx, root, lec)
		if err != nil {
			return result, err
		}
		manifest.Timeline = &timeline
		result.after, err = encodeLectureManifest(manifest)
		return result, err
	}
	if err != nil {
		return result, err
	}
	result.before = raw
	fields["timeline"], _ = json.Marshal(timeline)
	result.after, err = encodeLectureManifest(fields)
	return result, err
}

// Update the portable note index after the Markdown and SQLite have committed.
// An unavailable manifest never turns a successful note edit into an error.
func (l *Library) updateLectureNotePaths(ctx context.Context, root *os.Root, lectureID, removed, added string) {
	if lectureID == "" {
		return
	}
	lec, err := l.Store.Lecture(ctx, lectureID)
	if err != nil || lec.Dir == "" || checkedStudyDir(root, lec.Dir, false) != nil {
		return
	}
	fields, _, err := readLectureManifestFields(ctx, root, lec)
	rel := lec.Dir + "/lecture.json"
	if errors.Is(err, os.ErrNotExist) {
		if added == "" {
			return // A withdrawal does not initialize a manifest.
		}
		manifest, err := l.lectureManifestSnapshot(ctx, root, lec)
		if err != nil {
			return
		}
		data, err := encodeLectureManifest(manifest)
		if err != nil {
			return
		}
		if _, err := root.Lstat(rel); errors.Is(err, os.ErrNotExist) {
			_ = filecommit.Replace(root, rel, bytes.NewReader(data), 0644)
		}
		return
	}
	if err != nil {
		return
	}
	var paths []string
	if declared, ok := fields["notes"]; ok && json.Unmarshal(declared, &paths) != nil {
		return
	}
	count := len(paths)
	if removed != "" {
		removed = strings.TrimPrefix(removed, lec.Dir+"/")
		paths = slices.DeleteFunc(paths, func(p string) bool { return p == removed })
	}
	changed := len(paths) != count
	if added != "" {
		added = strings.TrimPrefix(added, lec.Dir+"/")
		if !slices.Contains(paths, added) {
			paths = append(paths, added)
			changed = true
		}
	}
	if !changed {
		return
	}
	fields["notes"], _ = json.Marshal(paths)
	if data, err := encodeLectureManifest(fields); err == nil {
		_ = filecommit.Replace(root, rel, bytes.NewReader(data), 0644)
	}
}

// WriteLectureJSON refreshes the portable index from committed library state.
func (l *Library) WriteLectureJSON(ctx context.Context, lectureID string) error {
	l.mirrorMu.Lock()
	defer l.mirrorMu.Unlock()
	if err := l.recoverMirrors(ctx); err != nil {
		return err
	}
	return l.writeLectureJSONLocked(ctx, lectureID)
}

// Callers already holding mirrorMu refresh only after their index commit settles.
func (l *Library) writeLectureJSONLocked(ctx context.Context, lectureID string) error {
	lec, err := l.Store.Lecture(ctx, lectureID)
	if err != nil || lec.Dir == "" {
		return err
	}
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return err
	}
	defer root.Close()
	if err := checkedStudyDir(root, lec.Dir, false); err != nil {
		return err
	}
	fields, _, err := readLectureManifestFields(ctx, root, lec)
	if errors.Is(err, os.ErrNotExist) {
		fields = make(map[string]json.RawMessage)
	} else if err != nil {
		return err
	}

	manifest, err := l.lectureManifestSnapshot(ctx, root, lec)
	if err != nil {
		return err
	}
	owned, err := json.Marshal(manifest)
	if err != nil {
		return err
	}
	// Keep fields owned by other writers and retain the precision of their JSON.
	if err := json.Unmarshal(owned, &fields); err != nil {
		return err
	}
	after, err := encodeLectureManifest(fields)
	if err != nil {
		return err
	}
	return filecommit.Replace(root, lec.Dir+"/lecture.json", bytes.NewReader(after), 0644)
}

func lectureContainsAsset(dir, file string) bool {
	return canvasfiles.PortablePath(file) && strings.HasPrefix(file, dir+"/")
}
