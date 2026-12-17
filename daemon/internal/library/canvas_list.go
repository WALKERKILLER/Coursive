package library

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"io"
	"io/fs"
	"os"
	"slices"
	"sort"
	"strings"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/canvasfiles"
	"github.com/walkerkiller/coursive/daemon/internal/filecommit"
)

// Canvases of the library under one identity: nb:<hex> for notebooks and
// lec:<lecture id> for lecture canvases. A lecture canvas keeps its own title
// and pin in canvas-meta.json; recent use follows the latest explicit visit in the library.
// Contract: docs/specs/0038-local-canvas-files.md

// UntitledCanvas names a canvas started without a title.
const UntitledCanvas = "未命名画布"

type CanvasSummary struct {
	ID            string   `json:"id"`
	Kind          string   `json:"kind"`
	Title         string   `json:"title"`
	PackIDs       []string `json:"pack_ids"`
	Pinned        bool     `json:"pinned"`
	CardCount     int      `json:"card_count"`
	PendingDrafts int      `json:"pending_drafts"`
	UpdatedAt     int64    `json:"updated_at"`
	openedMillis  int64
	LastOpenedAt  int64 `json:"last_opened_at"`
}

// CanvasPatch changes a canvas's title, course or pin; LastOpenedAt records
// a visit on this device.
type CanvasPatch struct {
	Title        *string   `json:"title"`
	PackIDs      *[]string `json:"pack_ids"`
	Pinned       *bool     `json:"pinned"`
	LastOpenedAt *int64    `json:"last_opened_at"`
}

// lectureCanvasMeta is the lecture canvas sidecar.
type lectureCanvasMeta struct {
	ID        string `json:"id"`
	Title     string `json:"title,omitempty"`
	Pinned    bool   `json:"pinned,omitempty"`
	UpdatedAt int64  `json:"updated_at,omitempty"`
}

// LectureCanvasMetaFile is the lecture canvas sidecar name.
const LectureCanvasMetaFile = "canvas-meta.json"

type canvasRef struct {
	id, kind, raw, dir, title, course string
	packs                             []string
	pinned                            bool
	metaUpdated                       int64
}

// SplitCanvasID resolves the typed identity used by canvas endpoints.
func SplitCanvasID(id string) (kind, raw string, err error) {
	if raw, ok := strings.CutPrefix(id, "nb:"); ok && notebookID.MatchString(raw) {
		return "notebook", raw, nil
	}
	if raw, ok := strings.CutPrefix(id, "lec:"); ok && raw != "" && len(raw) <= 512 {
		return "lecture", raw, nil
	}
	return "", "", ErrStudyInvalid
}

func readLectureCanvasMeta(root *os.Root, dir string) (lectureCanvasMeta, error) {
	var m lectureCanvasMeta
	rel := dir + "/" + LectureCanvasMetaFile
	st, err := root.Lstat(rel)
	if err != nil {
		return m, err
	}
	if !st.Mode().IsRegular() || st.Size() > 8192 {
		return m, ErrStudyInvalid
	}
	f, err := root.Open(rel)
	if err != nil {
		return m, err
	}
	defer f.Close()
	err = json.NewDecoder(io.LimitReader(f, 8192)).Decode(&m)
	return m, err
}

// canvasRefLocked resolves id without creating directories. The caller holds studyMu.
func (l *Library) canvasRefLocked(ctx context.Context, root *os.Root, id string) (canvasRef, error) {
	kind, raw, err := SplitCanvasID(id)
	if err != nil {
		return canvasRef{}, err
	}
	if kind == "notebook" {
		n, err := readNotebook(root, raw)
		if err != nil {
			return canvasRef{}, err
		}
		return canvasRef{id: "nb:" + raw, kind: kind, raw: raw, dir: "notebooks/" + raw, title: n.Title, course: n.CourseID, packs: n.PackIDs, pinned: n.Pinned, metaUpdated: n.UpdatedAt}, nil
	}
	lec, err := l.Store.Lecture(ctx, raw)
	if errors.Is(err, sql.ErrNoRows) {
		return canvasRef{}, os.ErrNotExist
	}
	if err != nil {
		return canvasRef{}, err
	}
	ref := canvasRef{id: "lec:" + raw, kind: kind, raw: raw, dir: lec.Dir, title: lec.Title, course: lec.CourseID}
	if lec.CourseID != "" {
		ref.packs = []string{lec.CourseID}
	}
	if lec.Dir == "" {
		return ref, os.ErrNotExist
	}
	if err := checkedStudyDir(root, lec.Dir, false); err != nil {
		return ref, err
	}
	m, err := readLectureCanvasMeta(root, lec.Dir)
	if err == nil && m.ID == ref.id {
		if m.Title != "" {
			ref.title = m.Title
		}
		ref.pinned, ref.metaUpdated = m.Pinned, m.UpdatedAt
	} else if err != nil && !errors.Is(err, os.ErrNotExist) {
		var syntax *json.SyntaxError
		if !errors.As(err, &syntax) && !errors.Is(err, ErrStudyInvalid) {
			return ref, err
		}
	}
	return ref, nil
}

// hasCanvas reports whether dir holds a saved canvas in either format.
func hasCanvas(root *os.Root, dir string) (bool, error) {
	for _, name := range []string{canvasfiles.Directory, legacyStudyFile} {
		if _, err := root.Lstat(dir + "/" + name); err == nil {
			return true, nil
		} else if !errors.Is(err, os.ErrNotExist) {
			return false, err
		}
	}
	return false, nil
}

// canvasUpdated is the newest of the metadata time and the canvas files' times, in seconds.
func canvasUpdated(root *os.Root, ref canvasRef) int64 {
	at := ref.metaUpdated
	for _, rel := range []string{canvasfiles.Directory + "/changes", canvasfiles.Directory, legacyStudyFile, "notebook.json"} {
		if st, err := root.Lstat(ref.dir + "/" + rel); err == nil {
			at = max(at, st.ModTime().Unix())
		}
	}
	return at
}

func pendingDeskDrafts(root *os.Root, dir string, d StudyDocument) (int, error) {
	f, err := root.Open(dir + "/study-drafts")
	if errors.Is(err, os.ErrNotExist) {
		return 0, nil
	}
	if err != nil {
		return 0, err
	}
	defer f.Close()
	entries, err := f.ReadDir(-1)
	if err != nil {
		return 0, err
	}
	n := 0
	for _, e := range entries {
		if task, ok := strings.CutSuffix(e.Name(), ".json"); ok && notebookID.MatchString(task) && deskStatus(d, task).State == "pending" {
			n++
		}
	}
	return n, nil
}

func (l *Library) canvasSummaryLocked(root *os.Root, ref canvasRef, visits map[string]int64) (CanvasSummary, error) {
	s := CanvasSummary{ID: ref.id, Kind: ref.kind, Title: ref.title, PackIDs: []string{}, Pinned: ref.pinned, openedMillis: visits[ref.kind+"/"+ref.raw], LastOpenedAt: visits[ref.kind+"/"+ref.raw] / 1000}
	s.PackIDs = append(s.PackIDs, ref.packs...)
	d, err := readStudy(root, ref.dir)
	if err != nil {
		return s, err
	}
	s.CardCount = len(d.Objects) + len(d.PluginObjects)
	if s.PendingDrafts, err = pendingDeskDrafts(root, ref.dir, d); err != nil {
		return s, err
	}
	s.UpdatedAt = canvasUpdated(root, ref)
	return s, nil
}

func (l *Library) canvasVisits(ctx context.Context) (map[string]int64, error) {
	visits, err := l.Store.CanvasVisits(ctx)
	if err != nil {
		return nil, err
	}
	out := make(map[string]int64, len(visits))
	for _, v := range visits {
		out[v.Kind+"/"+v.ID] = v.OpenedAt
	}
	return out, nil
}

// skippedCanvas is a damaged or partly synced entry a listing leaves out.
func skippedCanvas(err error) bool {
	var syntax *json.SyntaxError
	var typ *json.UnmarshalTypeError
	return errors.Is(err, os.ErrNotExist) || errors.Is(err, ErrStudyInvalid) || errors.Is(err, ErrStudyLimit) ||
		errors.Is(err, ErrStudyConflict) || errors.As(err, &syntax) || errors.As(err, &typ)
}

// canvasIDs lists notebook ids and the ids of lectures with a folder, in pack
// when it is set. Which of them hold a saved canvas is decided under studyMu.
func (l *Library) canvasIDs(ctx context.Context, pack string) ([]string, error) {
	notebooks, err := l.Notebooks(pack)
	if err != nil {
		return nil, err
	}
	ids := make([]string, 0, len(notebooks))
	for _, n := range notebooks {
		ids = append(ids, "nb:"+n.ID)
	}
	courses, err := l.Store.Courses(ctx)
	if err != nil {
		return nil, err
	}
	for _, c := range courses {
		if pack != "" && c.ID != pack {
			continue
		}
		ls, err := l.Store.Lectures(ctx, c.ID)
		if err != nil {
			return nil, err
		}
		for _, lec := range ls {
			if lec.Dir != "" {
				ids = append(ids, "lec:"+lec.ID)
			}
		}
	}
	return ids, nil
}

// canvasRefsLocked resolves ids to canvases that hold a saved canvas, leaving
// out damaged or partly synced entries. The caller holds studyMu.
func (l *Library) canvasRefsLocked(ctx context.Context, root *os.Root, ids []string) ([]canvasRef, error) {
	var refs []canvasRef
	for _, id := range ids {
		ref, err := l.canvasRefLocked(ctx, root, id)
		if skippedCanvas(err) {
			continue
		}
		if err != nil {
			return nil, err
		}
		if ref.kind == "lecture" {
			if ok, err := hasCanvas(root, ref.dir); err != nil {
				return nil, err
			} else if !ok {
				continue
			}
		}
		refs = append(refs, ref)
	}
	return refs, nil
}

// ListCanvases lists notebooks and lecture canvases with a saved canvas,
// pinned first, then by latest visit and last change.
func (l *Library) ListCanvases(ctx context.Context, pack, q string, limit int) ([]CanvasSummary, error) {
	if limit < 0 {
		return nil, ErrStudyInvalid
	}
	visits, err := l.canvasVisits(ctx)
	if err != nil {
		return nil, err
	}
	ids, err := l.canvasIDs(ctx, pack)
	if err != nil {
		return nil, err
	}
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return nil, err
	}
	defer root.Close()
	refs, err := l.canvasRefsLocked(ctx, root, ids)
	if err != nil {
		return nil, err
	}
	q = strings.ToLower(strings.TrimSpace(q))
	out := []CanvasSummary{}
	for _, ref := range refs {
		if !strings.Contains(strings.ToLower(ref.title), q) {
			continue
		}
		s, err := l.canvasSummaryLocked(root, ref, visits)
		if skippedCanvas(err) {
			continue
		}
		if err != nil {
			return nil, err
		}
		out = append(out, s)
	}
	sort.Slice(out, func(i, j int) bool {
		a, b := out[i], out[j]
		if a.Pinned != b.Pinned {
			return a.Pinned
		}
		if a.openedMillis != b.openedMillis {
			return a.openedMillis > b.openedMillis
		}
		if a.UpdatedAt != b.UpdatedAt {
			return a.UpdatedAt > b.UpdatedAt
		}
		return a.ID < b.ID
	})
	if limit > 0 && len(out) > limit {
		out = out[:limit]
	}
	return out, nil
}

// CanvasSummaryOf returns the summary of one canvas.
func (l *Library) CanvasSummaryOf(ctx context.Context, id string) (CanvasSummary, error) {
	visits, err := l.canvasVisits(ctx)
	if err != nil {
		return CanvasSummary{}, err
	}
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return CanvasSummary{}, err
	}
	defer root.Close()
	ref, err := l.canvasRefLocked(ctx, root, id)
	if err != nil {
		return CanvasSummary{}, err
	}
	return l.canvasSummaryLocked(root, ref, visits)
}

func (l *Library) validateCanvasCourses(ctx context.Context, packs []string) error {
	if len(packs) > 32 {
		return ErrStudyLimit
	}
	for i, course := range packs {
		if course == "" || len(course) > 512 || slices.Contains(packs[:i], course) {
			return ErrStudyInvalid
		}
		if _, err := l.Store.Course(ctx, course); err != nil {
			return err
		}
	}
	return nil
}

// CreateCanvas starts a notebook associated with its selected courses.
func (l *Library) CreateCanvas(ctx context.Context, title string, packs []string) (CanvasSummary, error) {
	if strings.TrimSpace(title) == "" {
		title = UntitledCanvas
	}
	n, err := l.createNotebook(ctx, title, packs)
	if err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return CanvasSummary{}, ErrStudyInvalid
		}
		return CanvasSummary{}, err
	}
	return l.CanvasSummaryOf(ctx, "nb:"+n.ID)
}

func (l *Library) CreateDeskCanvas(ctx context.Context, operation, title string, packs []string) (CanvasSummary, error) {
	n, e := l.createNotebookID(ctx, materialHash([]byte(operation))[:32], title, packs)
	if e != nil {
		return CanvasSummary{}, e
	}
	return l.CanvasSummaryOf(ctx, "nb:"+n.ID)
}
func (l *Library) PatchCanvas(ctx context.Context, id string, p CanvasPatch) (CanvasSummary, error) {
	kind, raw, err := SplitCanvasID(id)
	if err != nil {
		return CanvasSummary{}, err
	}
	if p.LastOpenedAt != nil {
		if *p.LastOpenedAt < 0 {
			return CanvasSummary{}, ErrStudyInvalid
		}
		if err := l.VisitCanvas(ctx, kind, raw); err != nil {
			return CanvasSummary{}, err
		}
	}
	if p.Title != nil || p.PackIDs != nil || p.Pinned != nil {
		if err := l.patchCanvasMeta(ctx, id, p); err != nil {
			return CanvasSummary{}, err
		}
	}
	return l.CanvasSummaryOf(ctx, id)
}

func (l *Library) patchCanvasMeta(ctx context.Context, id string, p CanvasPatch) error {
	course := ""
	if p.PackIDs != nil {
		if strings.HasPrefix(id, "lec:") {
			return ErrStudyInvalid
		}
		if err := l.validateCanvasCourses(ctx, *p.PackIDs); err != nil {
			if errors.Is(err, sql.ErrNoRows) {
				return ErrStudyInvalid
			}
			return err
		}
		if len(*p.PackIDs) > 0 {
			course = (*p.PackIDs)[0]
		}
	}
	title := ""
	if p.Title != nil {
		title = strings.TrimSpace(*p.Title)
		if title == "" || len(title) > 512 {
			return ErrStudyInvalid
		}
	}
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return err
	}
	defer root.Close()
	ref, err := l.canvasRefLocked(ctx, root, id)
	if err != nil {
		return err
	}
	return writeCanvasMeta(root, ref, p, title, course)
}

func writeCanvasMeta(root *os.Root, ref canvasRef, p CanvasPatch, title, course string) error {
	rel := ref.dir + "/notebook.json"
	if ref.kind == "lecture" {
		rel = ref.dir + "/" + LectureCanvasMetaFile
	}
	// Patch the stored object so fields written by other versions survive.
	fields := map[string]json.RawMessage{}
	if b, err := root.ReadFile(rel); err == nil {
		if err := json.Unmarshal(b, &fields); err != nil && ref.kind == "notebook" {
			return err
		}
	} else if !errors.Is(err, os.ErrNotExist) || ref.kind == "notebook" {
		return err
	}
	if ref.kind == "lecture" {
		var stored string
		if json.Unmarshal(fields["id"], &stored) != nil || stored != ref.id {
			fields = map[string]json.RawMessage{}
		}
	}
	set := func(key string, v any) error {
		b, err := json.Marshal(v)
		fields[key] = b
		return err
	}
	errs := []error{set("id", ref.id), set("updated_at", time.Now().Unix())}
	if ref.kind == "notebook" {
		errs[0] = set("id", ref.raw)
	}
	if p.Title != nil {
		errs = append(errs, set("title", title))
	}
	if p.PackIDs != nil {
		errs = append(errs, set("course_id", course), set("pack_ids", *p.PackIDs))
	}
	if p.Pinned != nil {
		errs = append(errs, set("pinned", *p.Pinned))
	}
	if err := errors.Join(errs...); err != nil {
		return err
	}
	b, err := json.Marshal(fields)
	if err != nil {
		return err
	}
	return filecommit.PrivateBytes(root, rel, b)
}

// DeleteCanvas removes a notebook with its files, or a lecture canvas's
// cards, ink and drafts; the lecture and its media stay. With onlyEmpty it
// removes only an untitled notebook that was never saved.
func (l *Library) DeleteCanvas(ctx context.Context, id string, onlyEmpty bool) error {
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return err
	}
	defer root.Close()
	ref, err := l.canvasRefLocked(ctx, root, id)
	if err != nil {
		return err
	}
	if onlyEmpty {
		if ref.kind != "notebook" || ref.title != UntitledCanvas {
			return ErrStudyConflict
		}
		d, err := readStudy(root, ref.dir)
		if err != nil {
			return err
		}
		if d.Revision != 0 || len(d.Objects)+len(d.PluginObjects)+len(d.Strokes) != 0 {
			return ErrStudyConflict
		}
		for _, name := range []string{"study-assets", "study-drafts", "study-conversations", legacyStudyFile} {
			if _, err := root.Lstat(ref.dir + "/" + name); err == nil {
				return ErrStudyConflict
			} else if !errors.Is(err, os.ErrNotExist) {
				return err
			}
		}
	}
	if onlyEmpty {
		// Finder and other native editors can add an original without taking studyMu.
		// Detach the notebook from its public path before testing the directory.
		// Never recursively remove materials, even if a writer still has it open.
		if err := root.Remove(ref.dir + "/materials"); err != nil && !errors.Is(err, os.ErrNotExist) {
			return ErrStudyConflict
		}
		stage := ref.dir + ".cleanup-" + studyID()
		if err = root.Rename(ref.dir, stage); err != nil {
			return err
		}
		if err := root.Remove(stage + "/materials"); err != nil && !errors.Is(err, os.ErrNotExist) {
			return errors.Join(ErrStudyConflict, root.Rename(stage, ref.dir))
		}
		entries, err := fs.ReadDir(root.FS(), stage)
		if err != nil {
			return errors.Join(err, root.Rename(stage, ref.dir))
		}
		for _, entry := range entries {
			if entry.Name() != canvasfiles.Directory && entry.Name() != "notebook.json" {
				return errors.Join(ErrStudyConflict, root.Rename(stage, ref.dir))
			}
		}
		if err := root.RemoveAll(stage); err != nil {
			return err
		}
	} else if ref.kind == "notebook" {
		err = root.RemoveAll(ref.dir)
	} else {
		for _, name := range []string{canvasfiles.Directory, legacyStudyFile, "study-drafts", LectureCanvasMetaFile} {
			if err = root.RemoveAll(ref.dir + "/" + name); err != nil {
				break
			}
		}
	}
	if err != nil {
		return err
	}
	_, err = l.Store.DB.ExecContext(ctx, "DELETE FROM canvas_visits WHERE kind=? AND id=?", ref.kind, ref.raw)
	return err
}
