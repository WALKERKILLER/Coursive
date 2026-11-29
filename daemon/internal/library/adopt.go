package library

import (
	"context"
	"encoding/json"
	"errors"
	"os"
	"path"
	"path/filepath"
	"strings"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/canvasfiles"
	"github.com/walkerkiller/coursive/daemon/internal/store"
)

// A library copied from another device (backup restore, WebDAV sync) brings
// its files but not the index rows that point at them. reindexLectures
// adopts courses, lectures, their folders, local files and slides from
// course.json, lecture.json and slides/index.json, so the lectures show as
// downloaded. The index retains personal course metadata and usable remote
// slide addresses.

type courseMeta struct {
	ID       string          `json:"id"`
	Title    string          `json:"title"`
	Alias    string          `json:"alias"`
	Teacher  string          `json:"teacher"`
	Teachers json.RawMessage `json:"teachers"`
	College  string          `json:"college"`
	Term     string          `json:"term"`
	Source   string          `json:"source"`
	URL      string          `json:"source_url"`
}

func isoUnix(s string) int64 {
	if t, err := time.Parse(time.RFC3339, s); err == nil {
		return t.Unix()
	}
	return 0
}

func readMeta(p string, v any) bool {
	b, err := os.ReadFile(p)
	return err == nil && json.Unmarshal(b, v) == nil
}

func (l *Library) reindexLectures(ctx context.Context) (int, error) {
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return 0, err
	}
	defer root.Close()
	count := 0
	courses, _ := filepath.Glob(filepath.Join(l.Abs("courses"), "*", "course.json"))
	for _, cp := range courses {
		var cm courseMeta
		if !readMeta(cp, &cm) || cm.ID == "" {
			continue
		}
		cdir := l.Rel(filepath.Dir(cp))
		if l.Store.AdoptCourse(ctx, store.Course{ID: cm.ID, Title: cm.Title, Alias: cm.Alias, Teacher: cm.Teacher,
			Teachers: cm.Teachers, College: cm.College, Term: cm.Term, Source: cm.Source, URL: cm.URL, Dir: cdir}) != nil {
			continue
		}
		lectures, _ := filepath.Glob(filepath.Join(filepath.Dir(cp), "*", "lecture.json"))
		for _, lp := range lectures {
			if err := ctx.Err(); err != nil {
				return count, err
			}
			var lm lectureManifest
			if !readMeta(lp, &lm) || lm.ID == "" || lm.CourseID != cm.ID {
				continue
			}
			dir := l.Rel(filepath.Dir(lp))
			if l.Store.AdoptLecture(ctx, store.Lecture{ID: lm.ID, CourseID: lm.CourseID, Title: lm.Title, Date: lm.Date,
				BeginAt: isoUnix(lm.BeginAt), EndAt: isoUnix(lm.EndAt), Lecturer: lm.Lecturer, Room: lm.Room, URL: lm.URL,
				HasPlayback: lm.DurationS > 0, DurationS: lm.DurationS, Dir: dir}) != nil {
				continue
			}
			lec, err := l.Store.Lecture(ctx, lm.ID)
			if err != nil || lec.Dir != dir || lec.CourseID != lm.CourseID {
				continue // the index keeps this lecture in another folder
			}
			n, err := l.reindexLectureAssets(ctx, root, lec, lm.Files)
			count += n
			if err != nil {
				return count, err
			}
		}
	}
	return count, nil
}

func (l *Library) reindexLectureAssets(ctx context.Context, root *os.Root, lecture store.Lecture, files []lectureManifestFile) (int, error) {
	// Only explicit inventories can withdraw a previous asset. Resolve old
	// directories before indexing a frame that may have moved to a new one.
	var declared map[string]string
	if files != nil && checkedStudyDir(root, lecture.Dir, false) == nil {
		declared = make(map[string]string)
		for _, file := range files {
			fullPath := lecture.Dir + "/" + file.Path
			if !canvasfiles.PortablePath(file.Path) || file.Kind == "" || declared[fullPath] != "" {
				declared = nil
				break
			}
			declared[fullPath] = file.Kind
		}
	}
	if err := l.pruneMissingLectureAssets(ctx, root, lecture, declared); err != nil {
		return 0, err
	}

	count := 0
	for _, file := range files {
		if file.Kind == "transcript" && file.Path == transcriptSRT {
			continue // The SRT reader installs the segments with this asset.
		}
		asset := store.Asset{LectureID: lecture.ID, Kind: file.Kind, Path: lecture.Dir + "/" + file.Path, Bytes: file.Bytes, Meta: file.Meta}
		if file.Kind == "slides" {
			if !canvasfiles.PortablePath(file.Path) {
				continue
			}
			frames, err := readSlideInventory(ctx, root, asset)
			if err != nil {
				continue
			}
			if err := l.Store.IndexSlideInventory(ctx, asset, frames); err != nil {
				return count, err
			}
			count++
			continue
		}
		if file.Kind == "video" || file.Kind == "transcript" {
			if !canvasfiles.PortablePath(file.Path) {
				continue
			}
			f, err := courseFileOpen(root, asset.Path)
			if err != nil {
				continue
			}
			info, err := f.Stat()
			f.Close()
			if err != nil {
				continue
			}
			asset.Bytes = info.Size()
			if err := l.Store.PutAsset(ctx, asset); err != nil {
				return count, err
			}
			count++
			continue
		}
		info, err := os.Stat(l.Abs(asset.Path))
		if err != nil || strings.Contains(file.Path, "..") {
			continue
		}
		if !info.IsDir() {
			asset.Bytes = info.Size()
		}
		if l.Store.PutAsset(ctx, asset) == nil {
			count++
		}
	}
	return count, nil
}

// reindexLectureText reads the active lecture folder. Its pruning pass during
// manifest adoption handles confirmed withdrawals.
func (l *Library) reindexLectureText(ctx context.Context) (int, error) {
	dirs, err := l.Store.LectureDirectories(ctx)
	if err != nil || len(dirs) == 0 {
		return 0, err
	}
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return 0, err
	}
	defer root.Close()
	count := 0
	for id, dir := range dirs {
		if err := ctx.Err(); err != nil {
			return count, err
		}
		if checkedStudyDir(root, dir, false) != nil {
			continue
		}
		manifest, err := mirrorFileBytes(root, dir+"/lecture.json")
		var meta lectureManifest
		if err != nil || json.Unmarshal(manifest, &meta) != nil || meta.ID != id {
			continue
		}
		written, err := l.reindexTranscript(ctx, root, id, dir, meta.Files)
		if err != nil {
			return count, err
		}
		if written {
			count++
		}
		if raw, err := mirrorFileBytes(root, dir+"/timeline.txt"); err == nil && raw != nil {
			if chapters := ParseTimeline(string(raw)); len(chapters) != 0 && l.Store.ReplaceTimeline(ctx, id, chapters) == nil {
				count++
			}
		}
	}
	return count, nil
}

// Portable inventory updates and file deletions may arrive in either order.
// Retire derived rows when both confirm the withdrawal.
func (l *Library) pruneMissingLectureAssets(ctx context.Context, root *os.Root, lecture store.Lecture, declared map[string]string) error {
	assets, err := l.Store.Assets(ctx, lecture.ID)
	if err != nil {
		return err
	}
	dir := lecture.Dir
	keepTranscript := declared == nil
	for _, kind := range declared {
		keepTranscript = keepTranscript || kind == "transcript"
	}
	hasTranscript := lecture.Segments > 0
	for _, a := range assets {
		switch a.Kind {
		case "courseware":
			if strings.HasPrefix(a.Path, dir+"/courseware/") && path.Clean(a.Path) == a.Path {
				if _, err := os.Lstat(l.Abs(a.Path)); os.IsNotExist(err) {
					l.Store.DeleteAsset(ctx, lecture.ID, a.Kind, a.Path)
				}
			}
		case "slides":
			if declared == nil || declared[a.Path] != "" || !lectureContainsAsset(dir, a.Path) {
				continue
			}
			if missingLectureFile(root, a.Path+"/"+slideIndexName) {
				if err := l.Store.ForgetSlideInventory(ctx, a); err != nil {
					return err
				}
			}
		case "video":
			if declared != nil && declared[a.Path] == "" && lectureContainsAsset(dir, a.Path) && missingLectureFile(root, a.Path) {
				if err := l.Store.DeleteAsset(ctx, lecture.ID, a.Kind, a.Path); err != nil {
					return err
				}
			}
		case "transcript":
			hasTranscript = true
			keepTranscript = keepTranscript || !lectureContainsAsset(dir, a.Path) || !missingLectureFile(root, a.Path)
		}
	}
	if hasTranscript && !keepTranscript &&
		missingLectureFile(root, dir+"/"+transcriptSRT) && missingLectureFile(root, dir+"/"+transcriptMarkdown) {
		return l.Store.ReplaceTranscript(ctx, "", lecture.ID, nil, nil, nil)
	}
	return nil
}

func missingLectureFile(root *os.Root, rel string) bool {
	if err := checkedStudyDir(root, path.Dir(rel), false); err != nil {
		return errors.Is(err, os.ErrNotExist)
	}
	_, err := root.Lstat(rel)
	return errors.Is(err, os.ErrNotExist)
}

func readSlideInventory(ctx context.Context, root *os.Root, asset store.Asset) ([]store.Slide, error) {
	if err := checkedStudyDir(root, asset.Path, false); err != nil {
		return nil, err
	}
	raw, err := readBoundedStudyFile(ctx, root, asset.Path+"/"+slideIndexName)
	if err != nil {
		return nil, err
	}
	var index slideInventory
	if err := json.Unmarshal(raw, &index); err != nil || index.Items == nil ||
		(index.Schema != "" && index.Schema != slideInventorySchema) ||
		(index.LectureID != "" && index.LectureID != asset.LectureID) {
		return nil, ErrStudyInvalid
	}
	seenIdx := make(map[int]bool)
	slides := make([]store.Slide, 0, len(index.Items))
	for _, item := range index.Items {
		if item.Idx <= 0 || seenIdx[item.Idx] || item.TSec == nil || !validSlideName(item.File) {
			return nil, ErrStudyInvalid
		}
		seenIdx[item.Idx] = true
		frame := store.Slide{Idx: item.Idx, TSec: *item.TSec, IsKey: item.IsKey}
		rel := asset.Path + "/" + item.File
		file, err := slideFile(root, rel)
		if err != nil {
			return nil, err
		}
		if file != nil && file.Size() > 0 {
			frame.Path = rel
		}
		slides = append(slides, frame)
	}
	return slides, nil
}
