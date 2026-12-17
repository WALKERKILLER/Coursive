package library

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"path"
	"strings"

	canvasdoc "github.com/walkerkiller/coursive/daemon/internal/canvas"
	"github.com/walkerkiller/coursive/daemon/internal/vault/filecommit"
	"github.com/walkerkiller/coursive/daemon/internal/spaces"
)

func (l *Library) StudyConversation(ctx context.Context, lecture, id string, next *StudyConversation) (StudyConversation, error) {
	if !canvasdoc.ValidStudyID(id) {
		return StudyConversation{}, ErrStudyInvalid
	}
	defer l.entities.Acquire(l.boardKey(lecture))()
	root, dir, e := l.studyRoot(ctx, lecture)
	if e != nil {
		return StudyConversation{}, e
	}
	defer root.Close()
	var board spaces.Canvas
	if e = spaces.Read(root, dir+"/canvas.json", &board); e != nil {
		return StudyConversation{}, e
	}
	conv, location, e := l.Native.Snapshot().Conversation(board.ID, id)
	if e != nil {
		return StudyConversation{}, e
	}
	name := location + "/tree.json"
	old, e := canvasdoc.ReadStudyConversation(root, name, id)
	if e != nil || next == nil {
		return old, e
	}
	if next.ID != id || (next.Version != 1 && next.Version != 2) || next.Version < old.Version || next.Revision < 0 || len(next.Draft) > 16000 || len(next.TurnOrder) > 300 || len(next.Turns)+len(next.Inactive) > 300 || len(next.Query.Objects) > canvasdoc.MaxStudyObjects {
		return old, ErrStudyInvalid
	}
	if next.Revision != old.Revision {
		return old, ErrStudyConflict
	}
	if next.ContextScope == "" {
		next.ContextScope = "selected"
	}
	if canvasdoc.IsStandalone(ctx, lecture) && next.ContextScope != "selected" {
		return old, ErrStudyInvalid
	}
	if next.ContextScope != "selected" && next.ContextScope != "course" {
		return old, ErrStudyInvalid
	}
	if next.Version == 1 && (next.ContextScope != "selected" || len(next.DraftAttachments) > 0) {
		return old, ErrStudyInvalid
	}
	if e = canvasdoc.ValidateStudyAttachments(root, dir, next.DraftAttachments); e != nil {
		return old, e
	}
	seen := map[string]bool{}
	for _, t := range append(append([]StudyTurn{}, next.Turns...), next.Inactive...) {
		if a := t.AmbientFocus; a != nil && ((a.Kind != "card" && a.Kind != "passage") || !canvasdoc.ValidTurnFocus([]StudyFocusChip{*a})) {
			return old, ErrStudyInvalid
		}
		if !canvasdoc.ValidTurnFocus(t.Chips) || !canvasdoc.ValidStudyID(t.ID) || seen[t.ID] || len(t.Question) > 16000 || len(t.Answer) > 48000 || len(t.Thinking) > 48000 || t.ThinkingMs < 0 || len(t.ContextKey) > 128 || len(t.Error) > 4000 || len(t.Result) > 400000 || !canvasdoc.ValidStudyTurnResult(t.Result) {
			return old, ErrStudyInvalid
		}
		if t.ContextScope != "" && t.ContextScope != "selected" && t.ContextScope != "course" {
			return old, ErrStudyInvalid
		}
		if next.Version == 1 && (len(t.Attachments) > 0 || t.ContextScope == "course") {
			return old, ErrStudyInvalid
		}
		if len(t.RefFiles) > 12 {
			return old, ErrStudyInvalid
		}
		for _, ref := range t.RefFiles {
			canvas := board.ID
			if ref.Owner != canvas || ref.Source != "canvas" || ref.MaterialID != "" || !attachmentHash.MatchString(ref.Hash) || !canvasdoc.ValidMaterialPath(ref.Name, false) || path.Base(ref.Name) != ref.Name || ref.Size < 1 || ref.Size > StudyAssetLimit {
				return old, ErrStudyInvalid
			}
		}
		if e = canvasdoc.ValidateStudyAttachments(root, dir, t.Attachments); e != nil {
			return old, e
		}
		if e = canvasdoc.ValidateStudyCitations(t.Result); e != nil {
			return old, e
		}
		seen[t.ID] = true
		switch t.State {
		case "preparing", "running", "done", "error", "cancelled", "interrupted", "pending", "applied":
		default:
			return old, ErrStudyInvalid
		}
	}
	if next.ActiveLeafID != "" && (len(next.Turns) == 0 || next.Turns[len(next.Turns)-1].ID != next.ActiveLeafID) {
		return old, ErrStudyInvalid
	}
	for i, turn := range next.Turns {
		if turn.ParentID != "" && (i == 0 || next.Turns[i-1].ID != turn.ParentID) {
			return old, ErrStudyInvalid
		}
	}
	for _, turn := range next.Inactive {
		if turn.ParentID != "" && !seen[turn.ParentID] {
			return old, ErrStudyInvalid
		}
	}
	if old.Version == 1 && next.Version == 2 {
		if original, err := root.ReadFile(name); err == nil {
			backup := location + "/tree.pre-v2.json"
			if _, err = root.Lstat(backup); os.IsNotExist(err) {
				if e = filecommit.PrivateBytes(root, backup, original); e != nil {
					return old, e
				}
			} else if err != nil {
				return old, err
			}
		} else if !os.IsNotExist(err) {
			return old, err
		}
	}
	next.Revision++
	b, e := json.Marshal(next)
	if e != nil {
		return old, e
	}
	if len(b) > 4<<20 {
		return old, ErrStudyLimit
	}
	if e = l.Native.WriteTree(root, conv, b); e != nil {
		return old, e
	}
	return *next, nil
}

// Course material selection must resolve an indexed file in the workspace's own course.
// Original bytes are never changed. External imports still use the existing managed asset boundary.
func (l *Library) ImportStudyMaterial(ctx context.Context, lecture, rel string) (StudyImport, error) {
	var out StudyImport
	lec, e := l.Store.Lecture(ctx, lecture)
	if e != nil {
		return out, e
	}
	items, e := l.CourseCatalog(ctx, lec.CourseID)
	if e != nil {
		return out, e
	}
	var item *CatalogItem
	rel = l.currentCoursewarePath(ctx, rel)
	for i := range items {
		if items[i].Path == rel {
			item = &items[i]
			break
		}
	}
	if item == nil {
		return out, fmt.Errorf("%w：资料不属于当前课程", ErrStudyInvalid)
	}
	root, e := os.OpenRoot(l.Root)
	if e != nil {
		return out, e
	}
	defer root.Close()
	if path.Clean(rel) != rel || strings.Contains(rel, "\\") || canvasdoc.CheckedStudyDir(root, path.Dir(rel), false) != nil {
		return out, ErrStudyInvalid
	}
	st, e := root.Lstat(rel)
	if e != nil || !st.Mode().IsRegular() {
		return out, ErrStudyInvalid
	}
	if item.FileType == "mp4" || item.FileType == "mov" || item.FileType == "mkv" || item.FileType == "webm" {
		return StudyImport{Objects: []StudyObject{{ID: canvasdoc.StudyID(), Type: "video", Layer: "main", W: 640, H: 440, Title: item.Name, OriginalPath: item.Path, SourceLectureID: item.LectureID}}}, nil
	}
	f, e := root.Open(rel)
	if e != nil {
		return out, e
	}
	defer f.Close()
	out, e = l.ImportStudyModule(ctx, lecture, path.Base(item.Path), f)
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
	if canvasdoc.IsStandalone(ctx, lecture) {
		return nil, ErrStudyInvalid
	}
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
	rel = l.currentCoursewarePath(ctx, rel)
	if !hasCleanCoursePath(course, rel) {
		return nil, ErrStudyInvalid
	}
	root, e := os.OpenRoot(l.Root)
	if e != nil {
		return nil, e
	}
	defer root.Close()
	if e = canvasdoc.CheckedStudyDir(root, path.Dir(rel), false); e != nil {
		return nil, e
	}
	st, e := root.Lstat(rel)
	if e != nil {
		return nil, e
	}
	if !st.Mode().IsRegular() {
		return nil, ErrStudyInvalid
	}
	return root.Open(rel)
}
func (l *Library) StudyVideoSource(ctx context.Context, lecture, object string) (*os.File, error) {
	return l.studyMediaFile(ctx, lecture, object)
}
