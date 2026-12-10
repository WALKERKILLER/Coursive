package library

import (
	"context"
	"encoding/json"
	"errors"
	"io/fs"
	"os"
	"path"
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
	Description string          `json:"description,omitempty"`
	ID          string          `json:"id"`
	Title       string          `json:"title"`
	Alias       string          `json:"alias"`
	Teacher     string          `json:"teacher"`
	Teachers    json.RawMessage `json:"teachers"`
	College     string          `json:"college"`
	Term        string          `json:"term"`
	Source      string          `json:"source"`
	URL         string          `json:"source_url"`
}

func isoUnix(s string) int64 {
	if t, err := time.Parse(time.RFC3339, s); err == nil {
		return t.Unix()
	}
	return 0
}

// DiscoverCourseFolders checks only the top-level manifests of unindexed course
// folders. Media and transcripts are scanned only when a new course arrives.
func (l *Library) DiscoverCourseFolders(ctx context.Context, courses []store.Course) (bool, error) {
	knownDirs := make(map[string]bool, len(courses))
	knownIDs := make(map[string]bool, len(courses))
	for _, c := range courses {
		knownDirs[c.Dir] = true
		knownIDs[c.ID] = c.Dir != ""
	}
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return false, err
	}
	defer root.Close()
	if err = checkedLibraryDir(root, "courses", false); err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return false, nil
		}
		return false, err
	}
	entries, err := fs.ReadDir(root.FS(), "courses")
	if err != nil {
		return false, err
	}
	for _, entry := range entries {
		dir := "courses/" + entry.Name()
		if !entry.IsDir() || knownDirs[dir] {
			continue
		}
		var cm courseMeta
		if _, err := readLibraryManifest(ctx, root, dir+"/course.json", &cm); err != nil || cm.ID == "" || knownIDs[cm.ID] {
			continue
		}
		_, err = l.Reindex(ctx)
		return err == nil, err
	}
	return false, ctx.Err()
}
func (l *Library) reindexLectures(ctx context.Context) (int, error) {
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return 0, err
	}
	defer root.Close()
	count := 0
	if err := checkedLibraryDir(root, "courses", false); err != nil {
		return count, nil
	}
	library := root.FS()
	courses, _ := fs.ReadDir(library, "courses")
	for _, courseDir := range courses {
		if err := ctx.Err(); err != nil {
			return count, err
		}
		if !courseDir.IsDir() {
			continue
		}
		cdir := "courses/" + courseDir.Name()
		var cm courseMeta
		if _, err := readLibraryManifest(ctx, root, cdir+"/course.json", &cm); err != nil || cm.ID == "" {
			continue
		}
		if l.Store.AdoptCourse(ctx, store.Course{ID: cm.ID, Title: cm.Title, Alias: cm.Alias, Teacher: cm.Teacher,
			Teachers: cm.Teachers, College: cm.College, Description: cm.Description, Term: cm.Term, Source: cm.Source, URL: cm.URL, Dir: cdir}) != nil {
			continue
		}
		lectures, _ := fs.ReadDir(library, cdir)
		for _, lectureDir := range lectures {
			if err := ctx.Err(); err != nil {
				return count, err
			}
			if !lectureDir.IsDir() {
				continue
			}
			dir := cdir + "/" + lectureDir.Name()
			var lm lectureManifest
			if _, err := readLibraryManifest(ctx, root, dir+"/lecture.json", &lm); err != nil || lm.ID == "" || lm.CourseID != cm.ID {
				continue
			}
			if l.Store.AdoptLecture(ctx, store.Lecture{ID: lm.ID, CourseID: lm.CourseID, Title: lm.Title, Order: lm.Order, Date: lm.Date,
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
		if !canvasfiles.PortablePath(file.Path) {
			continue
		}
		asset := store.Asset{LectureID: lecture.ID, Kind: file.Kind, Path: lecture.Dir + "/" + file.Path, Bytes: file.Bytes, Meta: file.Meta}
		if file.Kind == "slides" {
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
		if err := checkedStudyDir(root, path.Dir(asset.Path), false); err != nil {
			continue
		}
		info, err := root.Lstat(asset.Path)
		if err != nil || (!info.Mode().IsRegular() && !info.IsDir()) {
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
	for _, folder := range dirs {
		if err := ctx.Err(); err != nil {
			return count, err
		}
		rel := folder.Dir + "/lecture.json"
		if !isStudyDir(path.Dir(rel)) {
			continue
		}
		var meta lectureManifest
		_, err := readLibraryManifest(ctx, root, rel, &meta)
		if err != nil || meta.ID != folder.ID || meta.CourseID != folder.CourseID {
			continue
		}
		written, err := l.reindexTranscript(ctx, root, folder.ID, folder.Dir, meta.Files)
		if err != nil {
			return count, err
		}
		if written {
			count++
		}
		written, err = l.reindexTimeline(ctx, root, folder.Dir, meta)
		if err != nil {
			return count, err
		}
		if written {
			count++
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
			if strings.HasPrefix(a.Path, dir+"/courseware/") && canvasfiles.PortablePath(a.Path) && missingLectureFile(root, a.Path) {
				l.Store.DeleteAsset(ctx, lecture.ID, a.Kind, a.Path)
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
