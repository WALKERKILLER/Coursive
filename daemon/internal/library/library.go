// Package library maps the SQLite index onto a human- and AI-readable folder
// tree. Files are the source of truth; Reindex rebuilds the database from them.
package library

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io/fs"
	"log"
	"os"
	"path"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/vault"

	"github.com/walkerkiller/coursive/daemon/internal/portable"

	"github.com/walkerkiller/coursive/daemon/internal/canvas"
	"github.com/walkerkiller/coursive/daemon/internal/media"
	"github.com/walkerkiller/coursive/daemon/internal/pluginfabric"
	"github.com/walkerkiller/coursive/daemon/internal/spaces"
	"github.com/walkerkiller/coursive/daemon/internal/store"
	"github.com/walkerkiller/coursive/daemon/internal/vault/filecommit"
)

type Templates struct {
	Course  string `json:"course"`  // vars: {title} {teacher} {term} {id}
	Lecture string `json:"lecture"` // vars: {date} {title} {sub_id} {lecturer}
}

var DefaultTemplates = Templates{Course: "{title}", Lecture: "{date} {title}"}

type Library struct {
	Native               *spaces.Catalog
	attachmentPaths      sync.Map // (canvas, digest) -> last verified relative material path
	PublishInk           func(string, []pluginfabric.InkSummary)
	Media                media.MediaProvider
	PDF                  PDFProvider
	Root                 string
	Store                *store.Store
	tpl                  atomic.Pointer[Templates]
	entities             vault.Entities
	commits              vault.Commits
	pendingCourseBatches map[string]courseFileReceipt // protected by commits
	artifactDownloads    map[string]struct{}          // reserved destinations, protected by commits

	// exportMu keeps publication and ownership checks in local exports ordered.
	exportMu sync.Mutex

	materialParses sync.Map
	keys           materialKeyCache

	// cardCache holds card text for search, by canvas id. Guarded by entities.
	cardCache map[string]canvasCards
}

func Open(root string, st *store.Store) (*Library, error) {
	dir, err := vault.CreateRoot(root, 0700)
	if err != nil {
		return nil, err
	}
	catalog, err := spaces.Initialize(dir)
	dir.Close()
	if err != nil {
		return nil, err
	}
	l := &Library{Root: root, Store: st, Native: catalog}
	l.SetTemplates(DefaultTemplates)
	l.writeReadme()
	l.commits.Lock()
	if err := l.recoverMirrors(context.Background()); err != nil {
		log.Printf("library: %v", err)
	} else {
		if err := l.pruneOrphanMirrorCommits(context.Background()); err != nil {
			log.Printf("prune mirror commits: %v", err)
		}
		if dir, err := os.OpenRoot(root); err == nil {
			if err := pruneCourseReceipts(dir, time.Now()); err != nil {
				log.Printf("expire course receipts: %v", err)
			}
			dir.Close()
		}
	}
	l.commits.Unlock()
	return l, nil
}

func (l *Library) SetTemplates(t Templates) {
	for {
		prior := l.tpl.Load()
		next := DefaultTemplates
		if prior != nil {
			next = *prior
		}
		if t.Course != "" {
			next.Course = t.Course
		}
		if t.Lecture != "" {
			next.Lecture = t.Lecture
		}
		if l.tpl.CompareAndSwap(prior, &next) {
			return
		}
	}
}

func (l *Library) templates() Templates {
	if t := l.tpl.Load(); t != nil {
		return *t
	}
	return DefaultTemplates
}

func (l *Library) boardKey(id string) string {
	if l.Native != nil {
		g := l.Native.Snapshot()
		if source, ok := g.Source(g.Canvases[id]); ok {
			id = source.LectureID
		}
	}
	return "canvas/" + id
}

func (l *Library) Abs(rel string) string { return filepath.Join(l.Root, filepath.FromSlash(rel)) }

// Rel converts an absolute path inside the library to a slash path.
func (l *Library) Rel(abs string) string {
	r, err := filepath.Rel(l.Root, abs)
	if err != nil {
		return abs
	}
	return filepath.ToSlash(r)
}

func openRootedDirectory(root *os.Root, rel string) (*os.Root, error) {
	return canvas.OpenRootedDirectory(root, rel)
}

// Read one regular JSON file from the retained library root. A zero limit
// retains the full-file behavior of snapshots that have no format size cap.
func readLibraryJSON(ctx context.Context, root *os.Root, rel string, maxBytes int64, view any) ([]byte, error) {
	if !fs.ValidPath(rel) || strings.Contains(rel, "\\") {
		return nil, ErrStudyInvalid
	}
	if dir := path.Dir(rel); dir != "." {
		if err := canvas.CheckedLibraryDir(root, dir, false); err != nil {
			return nil, err
		}
	}
	f, err := canvas.OpenRootedRegularFile(root, rel)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	before, err := f.Stat()
	if err != nil {
		return nil, err
	}
	raw, err := canvas.ReadMaterialBytes(ctx, f, maxBytes)
	if err != nil {
		return nil, err
	}
	current, err := root.Lstat(rel)
	if err != nil || !os.SameFile(before, current) || before.Size() != current.Size() || !before.ModTime().Equal(current.ModTime()) {
		return nil, canvas.FileChanged(rel)
	}
	if err := json.Unmarshal(raw, view); err != nil {
		return nil, ErrStudyInvalid
	}
	return raw, nil
}

func expand(tpl string, vars map[string]string) string {
	out := tpl
	for k, v := range vars {
		out = strings.ReplaceAll(out, "{"+k+"}", v)
	}
	return out
}

func (l *Library) courseDirName(c store.Course) string {
	tpl := l.templates().Course
	title := c.Title
	if c.Alias != "" {
		title = c.Alias
	}
	return Sanitize(expand(tpl, map[string]string{"title": title, "teacher": c.Teacher, "term": c.Term, "id": c.ID}), "课程-"+c.ID)
}

func (l *Library) lectureDirName(x store.Lecture) string {
	tpl := l.templates().Lecture
	date := x.Date
	if date != "" && strings.HasPrefix(x.Title, date) {
		date = "" // titles like "2026-09-14第3-4节" already carry the date
	}
	name := expand(tpl, map[string]string{"date": date, "title": x.Title, "sub_id": x.ID, "lecturer": x.Lecturer})
	return Sanitize(name, "节次-"+x.ID)
}

// EnsureLecture assigns stable folders for a lecture and writes metadata.
func (l *Library) EnsureLecture(ctx context.Context, lectureID string) (store.Course, store.Lecture, string, error) {
	l.commits.Lock()
	defer l.commits.Unlock()
	return l.ensureLectureLocked(ctx, lectureID)
}

func (l *Library) ensureLectureLocked(ctx context.Context, lectureID string) (store.Course, store.Lecture, string, error) {
	lec, err := l.Store.Lecture(ctx, lectureID)
	if err != nil {
		return store.Course{}, store.Lecture{}, "", fmt.Errorf("lecture %s not indexed: %w", lectureID, err)
	}
	c, err := l.Store.Course(ctx, lec.CourseID)
	if err != nil {
		return store.Course{}, store.Lecture{}, "", err
	}
	s, e := l.courseSpace(ctx, c)
	if e != nil {
		return c, lec, "", e
	}
	c.Dir = s.Dir()
	b, e := l.sourceCanvas(ctx, s, c, lec)
	if e != nil {
		return c, lec, "", e
	}
	lec.Dir = b.SourceDir(s)
	return c, lec, lec.Dir, nil
}

// EnsureCourse assigns a course its folder and returns it (relative).
func (l *Library) EnsureCourse(ctx context.Context, courseID string) (string, error) {
	l.commits.Lock()
	defer l.commits.Unlock()
	return l.ensureCourseLocked(ctx, courseID)
}

func (l *Library) ensureCourseLocked(ctx context.Context, courseID string) (string, error) {
	c, err := l.Store.Course(ctx, courseID)
	if err != nil {
		return "", err
	}
	space, err := l.courseSpace(ctx, c)
	if err != nil {
		return "", err
	}
	return space.Dir(), nil
}

// unique returns rel, or rel + " (id)" when another entity already owns it.
func (l *Library) unique(rel, id, metaFile string) string {
	b, err := os.ReadFile(filepath.Join(l.Abs(rel), metaFile))
	if err != nil {
		return rel
	}
	var m struct {
		ID string `json:"id"`
	}
	if json.Unmarshal(b, &m) == nil && m.ID != "" && m.ID != id {
		return rel + " (" + id + ")"
	}
	return rel
}

func writeJSON(path string, v any) error {
	dir, err := os.OpenRoot(filepath.Dir(path))
	if err != nil {
		return err
	}
	defer dir.Close()
	return writeRootedJSON(dir, filepath.Base(path), v)
}

func writeRootedJSON(dir *os.Root, name string, v any) error {
	b, err := json.MarshalIndent(v, "", "  ")
	if err != nil {
		return err
	}
	return filecommit.Replace(dir, name, bytes.NewReader(append(b, '\n')), 0644)
}

func (l *Library) writeCourseJSON(c store.Course) error {
	return writeJSON(filepath.Join(l.Abs(c.Dir), "course.json"), map[string]any{
		"schema": "coursive/course@1", "id": c.ID, "title": c.Title, "alias": c.Alias, "teacher": c.Teacher,
		"teachers": c.Teachers, "college": c.College, "term": c.Term,
		"description": c.Description, "source": c.Source, "source_url": c.URL,
	})
}

func timelineFile(dir string) string {
	if _, err := os.Stat(filepath.Join(dir, "timeline.txt")); err == nil {
		return "timeline.txt"
	}
	return ""
}

func NewID() string {
	var b [6]byte
	rand.Read(b[:])
	return time.Now().Format("20060102") + "-" + hex.EncodeToString(b[:])
}

func orDefault(s, d string) string {
	if s == "" {
		return d
	}
	return s
}

// ---- reindex ----

// Reindex rebuilds lectures copied from another device, transcript segments
// and notes from files on disk, so the database can always be deleted and
// regenerated.
func (l *Library) Reindex(ctx context.Context) (int, error) {
	return l.reindex(ctx, false)
}

// RepairAndReindex retries retained rollbacks before importing files.
func (l *Library) RepairAndReindex(ctx context.Context) (int, error) {
	return l.reindex(ctx, true)
}

func (l *Library) reindex(ctx context.Context, repair bool) (int, error) {
	defer l.commits.Rebuild()()
	if err := l.recoverMirrors(ctx); err != nil {
		return 0, err
	}
	if repair {
		if err := l.repairMirrorConflicts(ctx); err != nil {
			return 0, err
		}
	}
	count, err := l.reindexLectures(ctx)
	if err != nil {
		return count, err
	}
	if err := l.Store.RestoreProviderCatalog(ctx); err != nil {
		return count, err
	}
	if err := l.Store.RestorePreferences(ctx); err != nil {
		return count, err
	}
	textCount, err := l.reindexLectureText(ctx)
	count += textCount
	if err != nil {
		return count, err
	}
	noteCount, err := l.reindexNotes(ctx)
	count += noteCount
	if err != nil {
		return count, err
	}
	// The tail phases report a zero count instead of an error when the context
	// is already dead, so a deadline landing here must still fail the reindex.
	count += l.reindexSchedule(ctx) + l.reindexActivity(ctx) + l.reindexQuizzes(ctx)
	if err := ctx.Err(); err != nil {
		return count, err
	}
	return count, nil
}

// RemoveAsset deletes the local files of one artifact kind for a lecture and
// forgets them in the index. Returns the bytes freed.
func (l *Library) RemoveAsset(ctx context.Context, lectureID, kind string) (int64, error) {
	switch kind {
	case "transcript":
		return l.removeTranscript(ctx, lectureID)
	case "courseware", "parse":
		return l.removeCourseware(ctx, lectureID, "", kind == "parse")
	case "video", "slides":
		return l.removeLectureMedia(ctx, lectureID, kind)
	default:
		return 0, ErrStudyInvalid
	}
}

// DiskUsage walks a lecture folder (for the storage screen).
func (l *Library) DiskUsage(rel string) int64 {
	var total int64
	filepath.WalkDir(l.Abs(rel), func(_ string, d os.DirEntry, err error) error {
		if err == nil && !d.IsDir() {
			if fi, err := d.Info(); err == nil {
				total += fi.Size()
			}
		}
		return nil
	})
	return total
}

// SortedKinds is a stable order for asset chips.
func SortedKinds(k []string) []string {
	order := map[string]int{"video": 0, "slides": 1, "courseware": 2, "transcript": 3, "audio": 4, "material": 5}
	sort.Slice(k, func(i, j int) bool { return order[k[i]] < order[k[j]] })
	return k
}

func Sanitize(s, fallback string) string { return portable.Sanitize(s, fallback) }
func unixISO(t int64) string             { return portable.UnixISO(t) }
func fmtClock(ms int64) string           { return portable.Clock(ms) }
