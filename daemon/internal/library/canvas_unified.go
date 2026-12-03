package library

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"io"
	"os"
	"path"
	"slices"
	"sort"
	"strings"
	"time"
)

type CanvasHandle struct {
	CanonicalID string
	Kind        string
	Root        *os.Root
	Dir         string
	LectureID   string
	meta        Notebook
}

// The caller resolves the owning directory. Check the opened file and bound the
// actual read as well as its initial size, since a sync can replace or grow it.
func readCanvasBytes(root *os.Root, rel string, limit int64) ([]byte, error) {
	f, err := openRegularPath(root, rel)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	st, err := f.Stat()
	if err != nil {
		return nil, err
	}
	if st.Size() > limit {
		return nil, ErrStudyLimit
	}
	b, err := io.ReadAll(io.LimitReader(f, limit+1))
	if int64(len(b)) > limit {
		return nil, ErrStudyLimit
	}
	return b, err
}

func readCanvasJSON(root *os.Root, rel string, out any) error {
	b, err := readCanvasBytes(root, rel, 128<<10)
	if err != nil {
		return err
	}
	return json.Unmarshal(b, out)
}

// Scans isolate a missing or damaged entry. Direct reads retain the original
// error; a failed directory read or other filesystem I/O error aborts the scan.
func unavailableCanvasEntry(err error) bool {
	var syntax *json.SyntaxError
	var typ *json.UnmarshalTypeError
	return errors.Is(err, os.ErrNotExist) || errors.Is(err, ErrStudyInvalid) ||
		errors.Is(err, ErrStudyLimit) || errors.Is(err, ErrStudyConflict) ||
		errors.As(err, &syntax) || errors.As(err, &typ)
}

func validPackIDs(ids []string) bool {
	if len(ids) > 128 {
		return false
	}
	seen := map[string]bool{}
	for _, id := range ids {
		if strings.TrimSpace(id) == "" || len(id) > 512 || seen[id] {
			return false
		}
		seen[id] = true
	}
	return true
}
func (l *Library) setCanvasPacks(ctx context.Context, n *Notebook, ids []string) error {
	if !validPackIDs(ids) {
		return ErrStudyInvalid
	}
	for _, id := range ids {
		if _, err := l.Store.Course(ctx, id); err != nil {
			if errors.Is(err, sql.ErrNoRows) {
				return ErrStudyInvalid
			}
			return err
		}
	}
	n.PackIDs = append([]string{}, ids...)
	n.CourseID = ""
	if len(ids) > 0 {
		n.CourseID = ids[0]
	}
	return nil
}

// SplitCanvasID recognizes the public canvas address before any storage lookup.
func SplitCanvasID(id string) (kind, local string, valid bool) {
	kind, local, _ = strings.Cut(id, ":")
	return kind, local, kind == "lec" && local != "" || kind == "nb" && notebookID.MatchString(local)
}

// The caller owns Root. A notebook directory name is local to storage.
func (l *Library) resolveCanvas(ctx context.Context, id string) (CanvasHandle, error) {
	var h CanvasHandle
	kind, local, valid := SplitCanvasID(id)
	if !valid {
		return h, ErrStudyInvalid
	}
	if kind == "lec" {
		lecture := local
		lec, err := l.Store.Lecture(ctx, lecture)
		if err != nil {
			return h, err
		}
		root, dir, err := l.studyRoot(ctx, lecture)
		if err != nil {
			return h, err
		}
		n := Notebook{ID: id, Title: lec.Title, CourseID: lec.CourseID, PackIDs: []string{lec.CourseID}}
		err = readCanvasJSON(root, dir+"/canvas-meta.json", &n)
		if err != nil && !errors.Is(err, os.ErrNotExist) {
			root.Close()
			return h, err
		}
		if n.ID != id || !validPackIDs(n.PackIDs) {
			root.Close()
			return h, ErrStudyInvalid
		}
		return CanvasHandle{CanonicalID: id, Kind: "lecture", Root: root, Dir: dir, LectureID: lecture, meta: n}, nil
	}
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return h, err
	}
	n, err := readNotebook(root, local)
	if err != nil {
		root.Close()
		return h, err
	}
	return CanvasHandle{CanonicalID: id, Kind: "notebook", Root: root, Dir: "notebooks/" + local, meta: n}, nil
}

// openCanvasLocked finishes an interrupted document/sidecar publication before
// the caller reads or mutates their state. The caller holds studyMu throughout
// the operation and closes Root. File-only lookups use resolveCanvas.
func (l *Library) openCanvasLocked(ctx context.Context, id string) (CanvasHandle, error) {
	h, err := l.resolveCanvas(ctx, id)
	if err != nil {
		return CanvasHandle{}, err
	}
	if err := recoverCanvasTransaction(h); err != nil {
		h.Root.Close()
		return CanvasHandle{}, err
	}
	return h, nil
}

func (l *Library) CanvasDocument(ctx context.Context, id string, next *StudyDocument) (StudyDocument, error) {
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
	h, err := l.openCanvasLocked(ctx, id)
	if err != nil {
		return StudyDocument{}, err
	}
	defer h.Root.Close()
	if next == nil {
		return h.document()
	}
	if h.Kind == "notebook" {
		if err := l.validateCanvasProvenance(ctx, h, *next); err != nil {
			return StudyDocument{}, err
		}
	}
	old, err := h.document()
	if err != nil {
		return StudyDocument{}, err
	}
	priorEdges := map[string]StudyConnection{}
	for _, edge := range old.Connections {
		priorEdges[edge.ID] = edge
	}
	for i := range next.Connections {
		edge := &next.Connections[i]
		old := priorEdges[edge.ID]
		if edge.CommitID != "" && edge.CommitID != old.CommitID {
			return StudyDocument{}, ErrStudyInvalid
		}
		edge.CommitID = old.CommitID
		if edge.FromEdge == "" {
			edge.FromEdge = old.FromEdge
		}
		if edge.ToEdge == "" {
			edge.ToEdge = old.ToEdge
		}
	}
	owned := map[string]StudyObject{}
	for _, card := range old.Objects {
		owned[card.ID] = card
	}
	for i := range next.Objects {
		card := &next.Objects[i]
		prev := owned[card.ID]
		if card.CommitID != "" && card.CommitID != prev.CommitID || card.Origin != nil && (prev.Origin == nil || *prev.Origin != *card.Origin) {
			return StudyDocument{}, ErrStudyInvalid
		}
		card.CommitID = prev.CommitID
		card.Origin = prev.Origin
	}
	return l.saveStudy(ctx, h, *next)
}

type CanvasDockPlacement struct {
	Edge   string  `json:"edge"`
	Offset float64 `json:"offset"`
}
type CanvasDockState struct {
	Small bool                 `json:"small,omitempty"`
	Pen   *CanvasDockPlacement `json:"pen,omitempty"`
	Agent *CanvasDockPlacement `json:"agent,omitempty"`
}
type CanvasViewport struct {
	Camera       StudyCamera     `json:"camera"`
	CollapsedIDs []string        `json:"collapsed_ids"`
	DockState    CanvasDockState `json:"dock_state"`
}

func (v CanvasViewport) valid() bool {
	if !finite(v.Camera.X) || !finite(v.Camera.Y) || !finite(v.Camera.Z) || v.Camera.Z < 0.05 || v.Camera.Z > 8 || len(v.CollapsedIDs) > 2000 {
		return false
	}
	for _, dock := range []*CanvasDockPlacement{v.DockState.Pen, v.DockState.Agent} {
		if dock != nil && (!slices.Contains([]string{"left", "right", "top", "bottom"}, dock.Edge) || !finite(dock.Offset) || dock.Offset < 0 || dock.Offset > 1) {
			return false
		}
	}
	for _, key := range v.CollapsedIDs {
		if !validStudyID(key) {
			return false
		}
	}
	return true
}

func (l *Library) CanvasViewport(ctx context.Context, id string, next *CanvasViewport) (CanvasViewport, error) {
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
	var v CanvasViewport
	h, err := l.resolveCanvas(ctx, id)
	if err != nil {
		return v, err
	}
	defer h.Root.Close()
	rel := h.Dir + "/viewport.local.json"
	if next != nil {
		v = *next
		if !v.valid() {
			return v, ErrStudyInvalid
		}
		b, err := json.Marshal(v)
		if err != nil {
			return v, err
		}
		if len(b) > 128<<10 {
			return v, ErrStudyLimit
		}
		if st, err := h.Root.Lstat(rel); err == nil && !st.Mode().IsRegular() {
			return v, ErrStudyInvalid
		} else if err != nil && !errors.Is(err, os.ErrNotExist) {
			return v, err
		}
		return v, writeStudyBytes(h.Root, rel, b)
	}
	err = readCanvasJSON(h.Root, rel, &v)
	if err == nil && v.valid() {
		return v, nil
	}
	// A damaged preference can use the shared view. File access errors stay visible.
	var syntax *json.SyntaxError
	var typ *json.UnmarshalTypeError
	if err != nil && !errors.Is(err, os.ErrNotExist) && !errors.As(err, &syntax) && !errors.As(err, &typ) {
		return v, err
	}
	d, err := h.document()
	if err != nil {
		return v, err
	}
	v = CanvasViewport{Camera: d.Camera, CollapsedIDs: []string{}}
	for _, o := range d.Objects {
		if o.Collapsed {
			v.CollapsedIDs = append(v.CollapsedIDs, o.ID)
		}
	}
	return v, nil
}

type CanvasSummary struct {
	HomeCourseID  string   `json:"home_course_id,omitempty"`
	ID            string   `json:"id"`
	Kind          string   `json:"kind"`
	Title         string   `json:"title"`
	PackIDs       []string `json:"pack_ids"`
	Pinned        bool     `json:"pinned"`
	CardCount     int      `json:"card_count"`
	PendingDrafts int      `json:"pending_drafts"`
	UpdatedAt     int64    `json:"updated_at"`
	LastOpenedAt  int64    `json:"last_opened_at"`
}

type CanvasPatch struct {
	Title        *string   `json:"title"`
	PackIDs      *[]string `json:"pack_ids"`
	Pinned       *bool     `json:"pinned"`
	LastOpenedAt *int64    `json:"last_opened_at"`
}

func (h CanvasHandle) updatedAt() (int64, error) {
	st, err := h.Root.Lstat(h.Dir + "/study-canvas.json")
	if errors.Is(err, os.ErrNotExist) && h.Kind == "notebook" {
		st, err = h.Root.Lstat(h.Dir + "/notebook.json")
	}
	if err != nil {
		return 0, err
	}
	return max(h.meta.UpdatedAt, st.ModTime().Unix()), nil
}

func (h CanvasHandle) summary(d StudyDocument) (CanvasSummary, error) {
	n := h.meta
	s := CanvasSummary{ID: h.CanonicalID, Kind: h.Kind, Title: n.Title, PackIDs: n.PackIDs, Pinned: n.Pinned, LastOpenedAt: n.LastOpenedAt}
	drafts, err := pendingDrafts(h)
	if err != nil {
		return s, err
	}
	s.PendingDrafts = len(drafts)
	s.CardCount = len(d.Objects) + len(d.PluginObjects)
	s.UpdatedAt, err = h.updatedAt()
	return s, err
}

func (l *Library) ListCanvases(ctx context.Context, pack, q string, limit int) ([]CanvasSummary, error) {
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
	if limit < 0 {
		return nil, ErrStudyInvalid
	}
	out := []CanvasSummary{}
	err := l.walkCanvasDocumentsLocked(ctx, pack, q, func(h CanvasHandle, d StudyDocument) error {
		binding, e := readFolderBinding(h)
		if unavailableCanvasEntry(e) || binding.Parent != "" {
			return nil
		}
		if e != nil {
			return e
		}
		summary, err := h.summary(d)
		summary.HomeCourseID = binding.Course
		if unavailableCanvasEntry(err) {
			return nil
		}
		if err == nil {
			out = append(out, summary)
		}
		return err
	})
	if err != nil {
		return nil, err
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].Pinned != out[j].Pinned {
			return out[i].Pinned
		}
		if out[i].LastOpenedAt != out[j].LastOpenedAt {
			return out[i].LastOpenedAt > out[j].LastOpenedAt
		}
		if out[i].UpdatedAt != out[j].UpdatedAt {
			return out[i].UpdatedAt > out[j].UpdatedAt
		}
		return out[i].ID < out[j].ID
	})
	if limit > 0 && len(out) > limit {
		out = out[:limit]
	}
	return out, nil
}

// The caller holds studyMu. A visit borrows the open root and a document read
// after journal recovery. Directory and visitor I/O errors abort the scan.
func (l *Library) walkCanvasDocumentsLocked(ctx context.Context, pack, q string, visit func(CanvasHandle, StudyDocument) error) error {
	q = strings.ToLower(q)
	add := func(id string) error {
		h, err := l.openCanvasLocked(ctx, id)
		if unavailableCanvasEntry(err) {
			return nil
		}
		if err != nil {
			return err
		}
		defer h.Root.Close()
		if pack != "" && !slices.Contains(h.meta.PackIDs, pack) || !strings.Contains(strings.ToLower(h.meta.Title), q) {
			return nil
		}
		d, err := h.document()
		if unavailableCanvasEntry(err) {
			return nil
		}
		if err != nil {
			return err
		}
		return visit(h, d)
	}
	notes, err := l.notebooks(pack, nil)
	if err != nil {
		return err
	}
	for _, n := range notes {
		if err = add("nb:" + n.ID); err != nil {
			return err
		}
	}
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return err
	}
	defer root.Close()
	courses, err := l.Store.Courses(ctx)
	if err != nil {
		return err
	}
	for _, c := range courses {
		lectures, err := l.Store.Lectures(ctx, c.ID)
		if err != nil {
			return err
		}
		for _, lec := range lectures {
			if lec.Dir == "" {
				continue
			}
			if err := checkedStudyDir(root, lec.Dir, false); err != nil {
				if errors.Is(err, os.ErrNotExist) {
					continue
				}
				return err
			}
			if _, err := root.Lstat(lec.Dir + "/study-canvas.json"); errors.Is(err, os.ErrNotExist) {
				continue
			} else if err != nil {
				return err
			}
			if err := add("lec:" + lec.ID); err != nil {
				return err
			}
		}
	}
	return nil
}

func (l *Library) PatchCanvas(ctx context.Context, id string, patch CanvasPatch) (CanvasSummary, error) {
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
	h, err := l.openCanvasLocked(ctx, id)
	if err != nil {
		return CanvasSummary{}, err
	}
	defer h.Root.Close()
	return l.patchCanvas(ctx, h, patch)
}

func (l *Library) patchCanvas(ctx context.Context, h CanvasHandle, p CanvasPatch) (CanvasSummary, error) {
	n := h.meta
	if p.Title != nil {
		n.Title = strings.TrimSpace(*p.Title)
		if n.Title == "" || len(n.Title) > 512 {
			return CanvasSummary{}, ErrStudyInvalid
		}
	}
	if p.PackIDs != nil {
		if err := l.setCanvasPacks(ctx, &n, *p.PackIDs); err != nil {
			return CanvasSummary{}, err
		}
	}
	if p.Pinned != nil {
		n.Pinned = *p.Pinned
	}
	if p.LastOpenedAt != nil {
		if *p.LastOpenedAt < 0 {
			return CanvasSummary{}, ErrStudyInvalid
		}
		n.LastOpenedAt = *p.LastOpenedAt
	}
	n.SchemaVersion = 2
	if p.Title != nil || p.PackIDs != nil || p.Pinned != nil {
		n.UpdatedAt = time.Now().Unix()
	}
	rel := h.Dir + "/notebook.json"
	if h.Kind == "lecture" {
		rel = h.Dir + "/canvas-meta.json"
	}
	h.meta = n
	doc, err := h.document()
	if err != nil {
		return CanvasSummary{}, err
	}
	s, err := h.summary(doc)
	if err != nil {
		return s, err
	}
	b, err := json.Marshal(n)
	if err != nil {
		return s, err
	}
	err = writeStudyBytes(h.Root, rel, b)
	if err == nil {
		l.refreshCanvasIndex(ctx, h, doc)
	}
	return s, err
}

func (l *Library) CreateCanvas(ctx context.Context, title string, packs []string, lecture string, files ...string) (CanvasSummary, error) {
	if lecture == "" {
		if strings.TrimSpace(title) == "" {
			title = "未命名画布"
		}
		n, err := l.createBoundNotebook(ctx, title, packs, files, canvasFolderBinding{})
		if err != nil {
			return CanvasSummary{}, err
		}
		l.studyMu.Lock()
		defer l.studyMu.Unlock()
		h, err := l.openCanvasLocked(ctx, "nb:"+n.ID)
		if err != nil {
			return CanvasSummary{}, err
		}
		defer h.Root.Close()
		doc, err := h.document()
		if err != nil {
			return CanvasSummary{}, err
		}
		return h.summary(doc)
	}
	return l.attachCanvasFiles(ctx, "lec:"+lecture, title, packs, files, "", "")
}

func (l *Library) DeleteCanvas(ctx context.Context, id string) error {
	return l.deleteCanvas(ctx, id, false)
}
func (l *Library) DiscardEmptyCanvas(ctx context.Context, id string) error {
	return l.deleteCanvas(ctx, id, true)
}
func (l *Library) deleteCanvas(ctx context.Context, id string, onlyEmpty bool) error {
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
	h, err := l.resolveCanvas(ctx, id)
	if err != nil {
		return err
	}
	defer h.Root.Close()
	if onlyEmpty {
		if h.Kind != "notebook" || h.meta.Title != "未命名画布" {
			return ErrStudyConflict
		}
		d, err := h.document()
		if err != nil {
			return err
		}
		if len(d.Objects)+len(d.PluginObjects)+len(d.Strokes) != 0 {
			return ErrStudyConflict
		}
		// Preserve sidecars an older client cannot interpret when considering an automatic deletion.
		for _, name := range []string{"study-drafts", "study-conversations", "study-memory.json", "study-assets", "study-parts"} {
			if _, err := h.Root.Lstat(h.Dir + "/" + name); err == nil {
				return ErrStudyConflict
			} else if !errors.Is(err, os.ErrNotExist) {
				return err
			}
		}
	}
	if h.Kind == "lecture" {
		err = h.Root.Remove(h.Dir + "/study-canvas.json")
	} else {
		tabs, err := l.tabsOf(h, true)
		if err != nil {
			return err
		}
		if len(tabs.Tabs) > 1 {
			return ErrStudyConflict
		}
		if err := removeNotebookKeepingMaterials(h); err != nil {
			return err
		}
	}
	if err == nil {
		if _, e := l.Store.DB.ExecContext(ctx, "DELETE FROM canvases WHERE id=?", h.CanonicalID); e != nil {
			l.canvasIndexDirty = true
		}
	}
	return err
}

// canvasRoot opens the existing directory for file-scoped operations. The caller closes it.
func (l *Library) canvasRoot(ctx context.Context, id string) (*os.Root, string, error) {
	h, err := l.resolveCanvas(ctx, id)
	return h.Root, h.Dir, err
}

func (l *Library) canvasPackIDs(ctx context.Context, id string) ([]string, error) {
	h, err := l.resolveCanvas(ctx, id)
	if err != nil {
		return nil, err
	}
	defer h.Root.Close()
	return h.meta.PackIDs, nil
}

// Source paths are checked against the mounted packs, independently of the card's display text.
func (l *Library) canvasSourceCheck(ctx context.Context, h CanvasHandle) func(rel, lecture string) error {
	var catalog map[string]CatalogItem
	return func(rel, lecture string) error {
		if lecture != "" {
			lec, err := l.Store.Lecture(ctx, lecture)
			if err != nil || !slices.Contains(h.meta.PackIDs, lec.CourseID) {
				return ErrStudyInvalid
			}
		}
		if rel == "" {
			return nil
		}
		if !strings.HasPrefix(rel, h.Dir+"/study-assets/") {
			if catalog == nil {
				catalog = map[string]CatalogItem{}
				items, err := l.packCatalog(ctx, h.meta.PackIDs)
				if err != nil {
					return err
				}
				for _, item := range items {
					catalog[item.Path] = item
				}
			}
			item, ok := catalog[rel]
			if !ok || (lecture != "" && item.LectureID != lecture) {
				return ErrStudyInvalid
			}
		}
		if path.Clean(rel) != rel || strings.Contains(rel, "\\") || checkedStudyDir(h.Root, path.Dir(rel), false) != nil {
			return ErrStudyInvalid
		}
		st, err := h.Root.Lstat(rel)
		if err != nil || !st.Mode().IsRegular() {
			return ErrStudyInvalid
		}
		return nil
	}
}

func (l *Library) validateCanvasProvenance(ctx context.Context, h CanvasHandle, d StudyDocument) error {
	check := l.canvasSourceCheck(ctx, h)
	for _, o := range d.Objects {
		if err := check(o.OriginalPath, o.SourceLectureID); err != nil {
			return err
		}
		for _, a := range o.Sources {
			if err := check(a.OriginalPath, a.SourceLectureID); err != nil {
				return err
			}
		}
	}
	return nil
}
