package library

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path"
	"regexp"
	"slices"
	"sort"
	"strings"
)

// Conversation history is independent of layout undo; deleting a card retains its recoverable sidecar.
type StudyTurn struct {
	Attachments  []StudyAttachment `json:"attachments,omitempty"`
	ContextScope string            `json:"context_scope,omitempty"`
	ID           string            `json:"id"`
	Task         string            `json:"task,omitempty"`
	Question     string            `json:"question"`
	Answer       string            `json:"answer"`
	ContextKey   string            `json:"context_key"`
	State        string            `json:"state"`
	Error        string            `json:"error,omitempty"`
	Result       json.RawMessage   `json:"result,omitempty"`
}

// StudyEvidence is one citation the assistant host issued for a passage,
// transcript line or inspected region it read in a run (spec 0027).
type StudyEvidence struct {
	ID       string      `json:"id"`
	SourceID string      `json:"source_id"`
	Kind     string      `json:"kind"`
	Status   string      `json:"status"`
	Label    string      `json:"label,omitempty"`
	Anchor   StudyAnchor `json:"anchor"`
	// CourseSource identifies a passage read through course scope (spec 0029);
	// the app re-reads and revalidates it on click instead of storing its text.
	CourseSource *StudyCourseSource `json:"course_source,omitempty"`
}

// StudySuggestion is a next step the learner may choose; it runs nothing.
type StudySuggestion struct {
	Kind       string `json:"kind"`
	EvidenceID string `json:"evidence_id,omitempty"`
	Text       string `json:"text,omitempty"`
}

// StudyTurnResult is the part of a turn result the daemon understands.
// Older turns carry only sources and keep loading unchanged.
type StudyTurnResult struct {
	SchemaVersion int               `json:"schema_version,omitempty"`
	Evidence      []StudyEvidence   `json:"evidence,omitempty"`
	Suggestions   []StudySuggestion `json:"suggestions,omitempty"`
}

func validStudyTurnResult(raw json.RawMessage) bool {
	if len(raw) == 0 || string(raw) == "null" {
		return true
	}
	// Only answer provenance may be persisted alongside a turn.
	var fields map[string]json.RawMessage
	if json.Unmarshal(raw, &fields) != nil {
		return false
	}
	for key := range fields {
		switch key {
		case "schema_version", "sources", "evidence", "suggestions", "citations":
		default:
			return false
		}
	}
	var r StudyTurnResult
	if json.Unmarshal(raw, &r) != nil || r.SchemaVersion < 0 || r.SchemaVersion > 2 || len(r.Suggestions) > 2 || len(r.Evidence) > 24 {
		return false
	}
	issued := map[string]bool{}
	for _, e := range r.Evidence {
		if !studyEvidenceID.MatchString(e.ID) || issued[e.ID] || len(e.SourceID) > 120 || len(e.Label) > 400 || !validStudyAnchor(e.Anchor) ||
			(e.CourseSource != nil && (e.CourseSource.Text != "" || !validStudyCourseSource(*e.CourseSource))) {
			return false
		}
		issued[e.ID] = true
		switch e.Kind {
		case "exact_text", "timestamped_transcript", "visual_observation":
		default:
			return false
		}
		switch e.Status {
		case "verified", "stale", "unavailable":
		default:
			return false
		}
	}
	for _, s := range r.Suggestions {
		switch {
		case s.Kind == "open_source" && issued[s.EvidenceID] && s.Text == "":
		case s.Kind == "ask_followup" && s.EvidenceID == "" && s.Text != "" && len(s.Text) <= 600:
		case s.Kind == "propose_draft" && s.EvidenceID == "" && len(s.Text) <= 600:
		default:
			return false
		}
	}
	return true
}

var studyEvidenceID = regexp.MustCompile(`^e[0-9]{1,3}$`)

type StudyConversation struct {
	ContextScope     string              `json:"context_scope,omitempty"`
	DraftAttachments []StudyAttachment   `json:"draft_attachments,omitempty"`
	Version          int                 `json:"version"`
	Revision         int64               `json:"revision"`
	ID               string              `json:"id"`
	Draft            string              `json:"draft"`
	Query            StudyContextRequest `json:"query"`
	AllowImages      bool                `json:"allow_images"`
	Turns            []StudyTurn         `json:"turns"`
}

const conversationLimit = 4 << 20

func readStudyConversation(h CanvasHandle, id string) (StudyConversation, []byte, error) {
	out := StudyConversation{Version: 1, ID: id, Turns: []StudyTurn{}}
	if !validStudyID(id) {
		return out, nil, ErrStudyInvalid
	}
	dir := h.Dir + "/study-conversations"
	var b []byte
	e := checkedStudyDir(h.Root, dir, false)
	if e == nil {
		b, e = readCanvasBytes(h.Root, dir+"/"+id+".json", conversationLimit)
	}
	if errors.Is(e, os.ErrNotExist) {
		return out, nil, nil
	}
	if e != nil {
		return out, nil, e
	}
	// Previous conversation sidecars scoped the course recording separately.
	// Translate only the live binding. Archived turns retain their original sources.
	var saved struct {
		*StudyConversation
		Query struct {
			StudyContextRequest
			Enabled *bool `json:"include_video"`
			At      int64 `json:"video_ms"`
			From    int64 `json:"from_ms"`
			To      int64 `json:"to_ms"`
		} `json:"query"`
	}
	saved.StudyConversation = &out
	if e = json.Unmarshal(b, &saved); e != nil {
		return out, nil, e
	}
	if out.ID != id {
		return StudyConversation{}, nil, ErrStudyInvalid
	}
	out.Query = saved.Query.StudyContextRequest
	q := &out.Query
	const primary = "lecture"
	if saved.Query.Enabled != nil && slices.Contains(q.Objects, primary) {
		doc, err := h.document()
		i := slices.IndexFunc(doc.Objects, func(o StudyObject) bool { return o.ID == primary })
		visible := err == nil && i >= 0 && slices.ContainsFunc(doc.Layers, func(layer StudyLayer) bool {
			return layer.ID == doc.Objects[i].Layer && layer.Visible
		})
		courseRecording := visible && h.LectureID != "" && doc.Objects[i].courseStream() && doc.Objects[i].SourceLectureID == h.LectureID
		switch {
		case !visible || *saved.Query.Enabled != courseRecording:
			q.Objects = slices.DeleteFunc(q.Objects, func(id string) bool { return id == primary })
			delete(q.ObjectPages, primary)
			delete(q.Selections, primary)
			if q.Selection.ObjectID == primary {
				q.Selection = StudySelection{}
			}
		case courseRecording:
			if q.ObjectVideoMs == nil {
				q.ObjectVideoMs = map[string]int64{}
			}
			q.ObjectVideoMs[primary] = saved.Query.At
			delete(q.VideoRanges, primary)
			if saved.Query.From != 0 || saved.Query.To != 0 {
				if q.VideoRanges == nil {
					q.VideoRanges = map[string][]int64{}
				}
				q.VideoRanges[primary] = []int64{saved.Query.From, saved.Query.To}
			}
		}
	}
	if saved.Query.Enabled != nil && !slices.Contains(q.Objects, primary) {
		delete(q.ObjectVideoMs, primary)
		delete(q.VideoRanges, primary)
	}
	if out.ContextScope == "" {
		out.ContextScope = "selected"
	}
	return out, b, nil
}

func (l *Library) CanvasConversation(ctx context.Context, canvas, id string, next *StudyConversation) (StudyConversation, error) {
	if !validStudyID(id) {
		return StudyConversation{}, ErrStudyInvalid
	}
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
	h, e := l.openCanvasLocked(ctx, canvas)
	if e != nil {
		return StudyConversation{}, e
	}
	root, dir := h.Root, h.Dir
	defer root.Close()
	old, original, e := readStudyConversation(h, id)
	if e != nil || next == nil {
		return old, e
	}
	if next.ID != id || (next.Version != 1 && next.Version != 2) || next.Version < old.Version || next.Revision < 0 || len(next.Draft) > 16000 || len(next.Turns) > 300 || next.Query.sourceCount() > maxStudySources {
		return old, ErrStudyInvalid
	}
	if next.Revision != old.Revision {
		return old, ErrStudyConflict
	}
	if next.ContextScope == "" {
		next.ContextScope = "selected"
	}
	if next.ContextScope != "selected" && next.ContextScope != "course" {
		return old, ErrStudyInvalid
	}
	if next.Version == 1 && (next.ContextScope != "selected" || len(next.DraftAttachments) > 0) {
		return old, ErrStudyInvalid
	}
	if e = validateStudyAttachments(root, dir, next.DraftAttachments); e != nil {
		return old, e
	}
	seen := map[string]bool{}
	for _, t := range next.Turns {
		if !validStudyID(t.ID) || seen[t.ID] || len(t.Question) > 16000 || len(t.Answer) > 48000 || len(t.ContextKey) > 128 || len(t.Error) > 4000 || len(t.Result) > 400000 || !validStudyTurnResult(t.Result) {
			return old, ErrStudyInvalid
		}
		if t.ContextScope != "" && t.ContextScope != "selected" && t.ContextScope != "course" {
			return old, ErrStudyInvalid
		}
		if next.Version == 1 && (len(t.Attachments) > 0 || t.ContextScope == "course") {
			return old, ErrStudyInvalid
		}
		if e = validateStudyAttachments(root, dir, t.Attachments); e != nil {
			return old, e
		}
		if e = validateStudyCitations(t.Result); e != nil {
			return old, e
		}
		seen[t.ID] = true
		if t.Task != "" && t.Task != "propose_draft" {
			return old, ErrStudyInvalid
		}
		switch t.State {
		case "preparing", "running", "done", "error", "cancelled", "interrupted", "pending", "applied":
		default:
			return old, ErrStudyInvalid
		}
	}
	conversations := dir + "/study-conversations"
	if e = checkedStudyDir(root, conversations, true); e != nil {
		return old, e
	}
	if old.Version == 1 && next.Version == 2 && original != nil {
		backup := conversations + "/" + id + ".pre-v2.json"
		if _, err := root.Lstat(backup); os.IsNotExist(err) {
			if e = writeStudyBytes(root, backup, original); e != nil {
				return old, e
			}
		} else if err != nil {
			return old, err
		}
	}
	next.Revision++
	b, e := json.Marshal(next)
	if e != nil {
		return old, e
	}
	if len(b) > conversationLimit {
		return old, ErrStudyLimit
	}
	if e = writeStudyBytes(root, conversations+"/"+id+".json", b); e != nil {
		return old, e
	}
	return *next, nil
}

// Course material selection must resolve an indexed file in the workspace's own course.
// Original bytes are never changed. External imports still use the existing managed asset boundary.
func (l *Library) ImportCanvasMaterial(ctx context.Context, canvas, rel string) (StudyImport, error) {
	h, e := l.resolveCanvas(ctx, canvas)
	if e != nil {
		return StudyImport{}, e
	}
	defer h.Root.Close()
	items, e := l.packCatalog(ctx, h.meta.PackIDs)
	if e != nil {
		return StudyImport{}, e
	}
	return importPackFile(ctx, h.Root, h.Dir, items, rel)
}
func importPackFile(ctx context.Context, root *os.Root, dir string, items []CatalogItem, rel string) (StudyImport, error) {
	var out StudyImport
	var item *CatalogItem
	for i := range items {
		if items[i].Path == rel {
			item = &items[i]
			break
		}
	}
	if item == nil {
		return out, fmt.Errorf("%w：资料不属于当前课程", ErrStudyInvalid)
	}
	if path.Clean(rel) != rel || strings.Contains(rel, "\\") || checkedStudyDir(root, path.Dir(rel), false) != nil {
		return out, ErrStudyInvalid
	}
	st, e := root.Lstat(rel)
	if e != nil || !st.Mode().IsRegular() {
		return out, ErrStudyInvalid
	}
	if item.FileType == "mp4" || item.FileType == "mov" || item.FileType == "mkv" || item.FileType == "webm" {
		return StudyImport{Objects: []StudyObject{{ID: studyID(), Type: "video", Layer: "main", W: 640, H: 440, Title: item.Name, OriginalPath: item.Path, SourceLectureID: item.LectureID}}}, nil
	}
	f, e := root.Open(rel)
	if e != nil {
		return out, e
	}
	defer f.Close()
	out, e = importAssetAt(ctx, root, dir, path.Base(item.Path), f)
	if e == nil {
		for i := range out.Objects {
			out.Objects[i].SourceLectureID = item.LectureID
			out.Objects[i].OriginalPath = item.Path
		}
	}
	return out, e
}

// Material references stay confined to the indexed course and never relocate large recordings.
func (l *Library) StudyCourseSource(ctx context.Context, lecture, rel string) (*os.File, error) {
	lec, e := l.Store.Lecture(ctx, lecture)
	if e != nil {
		return nil, e
	}
	course, e := l.Store.Course(ctx, lec.CourseID)
	if e != nil {
		return nil, e
	}
	if course.Dir == "" || !strings.HasPrefix(rel, course.Dir+"/") || path.Clean(rel) != rel || strings.Contains(rel, "\\") {
		return nil, ErrStudyInvalid
	}
	for _, part := range strings.Split(rel, "/") {
		if strings.HasPrefix(part, ".") {
			return nil, ErrStudyInvalid
		}
	}
	root, e := os.OpenRoot(l.Root)
	if e != nil {
		return nil, e
	}
	defer root.Close()
	if checkedStudyDir(root, path.Dir(rel), false) != nil {
		return nil, ErrStudyInvalid
	}
	st, e := root.Lstat(rel)
	if e != nil || !st.Mode().IsRegular() {
		return nil, ErrStudyInvalid
	}
	return root.Open(rel)
}

// Sidebar conversations are stored entirely in their conversation sidecars.
// Legacy on-canvas conversation cards continue to address the same content.
func (l *Library) SidebarConversations(ctx context.Context, id string) ([]string, error) {
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
	root, dir, err := l.canvasRoot(ctx, id)
	if err != nil {
		return nil, err
	}
	defer root.Close()
	rel := dir + "/study-conversations"
	out := []string{}
	if err = checkedStudyDir(root, rel, false); os.IsNotExist(err) {
		return out, nil
	} else if err != nil {
		return nil, err
	}
	f, err := root.Open(rel)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	entries, err := f.ReadDir(-1)
	if err != nil {
		return nil, err
	}
	for _, entry := range entries {
		name := entry.Name()
		if !strings.HasPrefix(name, "sidebar-") || !strings.HasSuffix(name, ".json") {
			continue
		}
		id := strings.TrimSuffix(name, ".json")
		if !validStudyID(id) || strings.Contains(id, ".") {
			continue
		}
		info, err := entry.Info()
		if err != nil {
			return nil, err
		}
		if !info.Mode().IsRegular() {
			return nil, ErrStudyInvalid
		}
		out = append(out, id)
	}
	sort.Strings(out)
	return out, nil
}
