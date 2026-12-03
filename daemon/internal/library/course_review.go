package library

import (
	"context"
	"errors"
	"os"
	"strings"
	"unicode"
	"unicode/utf8"
)

// Reviews target one unambiguous primary board or a single available lecture.
func (l *Library) CourseReviewTarget(ctx context.Context, course string) (string, error) {
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
	if _, err := l.Store.Course(ctx, course); err != nil {
		return "", err
	}
	books, err := l.notebooks(course, func(h CanvasHandle) (bool, error) {
		b, err := readFolderBinding(h)
		if err != nil || b.Parent != "" {
			return false, err
		}
		return readableNotebook(h)
	})
	if err != nil {
		return "", err
	}
	if len(books) == 1 && len(books[0].PackIDs) == 1 {
		return "nb:" + books[0].ID, nil
	}
	if len(books) != 0 {
		return "", nil
	}
	lectures, err := l.Store.Lectures(ctx, course)
	if err != nil || len(lectures) != 1 {
		return "", err
	}
	lec := lectures[0]
	if lec.Dir != "" {
		root, err := os.OpenRoot(l.Root)
		if err != nil {
			return "", err
		}
		defer root.Close()
		err = checkedStudyDir(root, lec.Dir, false)
		if err == nil {
			h := CanvasHandle{Root: root, Dir: lec.Dir, Kind: "lecture", LectureID: lec.ID}
			_, err = h.document()
		}
		if err != nil && !errors.Is(err, os.ErrNotExist) {
			if unavailableCanvasEntry(err) {
				return "", nil
			}
			return "", err
		}
	}
	return "lec:" + lec.ID, nil
}

type CourseReviewRequest struct {
	CanvasID  string `json:"canvas_id"`
	SessionID string `json:"session_id"`
	TurnID    string `json:"turn_id"`
	Text      string `json:"text"`
}

type CourseReviewReceipt struct {
	CanvasID string `json:"canvas_id"`
	DraftID  string `json:"draft_id"`
	Status   string `json:"status"`
}

// StageCourseReview uses the original draft file as the receipt, including
// after acceptance or rejection. The caller authenticates the course session.
func (l *Library) StageCourseReview(ctx context.Context, course string, q CourseReviewRequest) (CourseReviewReceipt, bool, error) {
	var receipt CourseReviewReceipt
	if !validStudyID(q.SessionID) || !validStudyID(q.TurnID) || strings.TrimSpace(q.Text) == "" || utf8.RuneCountInString(q.Text) > 480 ||
		strings.IndexFunc(q.Text, unicode.IsControl) >= 0 || strings.ContainsAny(q.Text, "<>") ||
		strings.Contains(q.Text, "://") || strings.Contains(q.Text, "](") || strings.Contains(q.Text, "[[e:") {
		return receipt, false, ErrStudyInvalid
	}
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
	if lecture, ok := strings.CutPrefix(q.CanvasID, "lec:"); ok {
		// studyRoot can initialize a lecture directory. Verify ownership first.
		lec, err := l.Store.Lecture(ctx, lecture)
		if err != nil {
			return receipt, false, err
		}
		if lec.CourseID != course {
			return receipt, false, ErrStudyInvalid
		}
	} else if !strings.HasPrefix(q.CanvasID, "nb:") {
		return receipt, false, ErrStudyInvalid
	}
	h, err := l.openCanvasLocked(ctx, q.CanvasID)
	if err != nil {
		return receipt, false, err
	}
	defer h.Root.Close()
	if len(h.meta.PackIDs) != 1 || h.meta.PackIDs[0] != course {
		return receipt, false, ErrStudyInvalid
	}
	id := studyHash(strings.Join([]string{"course-review-v1", course, q.SessionID, q.TurnID}, "\x00"))[:32]
	receipt.CanvasID, receipt.DraftID = h.CanonicalID, id
	prior, err := readDraft(h, id)
	if err == nil {
		if prior.Author.Kind != "scheduled" || prior.Author.ID != "course-review" || len(prior.Operations) != 1 || prior.Operations[0].Card == nil || prior.Operations[0].Card.Text != q.Text {
			return CourseReviewReceipt{}, false, ErrStudyConflict
		}
		receipt.Status = prior.Status
		return receipt, false, nil
	}
	if !errors.Is(err, os.ErrNotExist) {
		return CourseReviewReceipt{}, false, err
	}
	doc, err := h.document()
	if err != nil {
		return CourseReviewReceipt{}, false, err
	}
	layerID := ""
	for _, layer := range doc.Layers {
		if layer.Visible && !layer.Locked {
			layerID = layer.ID
			break
		}
	}
	if layerID == "" {
		return CourseReviewReceipt{}, false, ErrStudyConflict
	}
	title := []rune(q.Text)
	if len(title) > 48 {
		title = append(title[:47], '…')
	}
	d := CanvasDraft{BaseRevision: doc.Revision, BaseHash: doc.BaseHash, Author: DraftAuthor{Kind: "scheduled", ID: "course-review", Label: "Coursive"}, Title: string(title),
		Operations: []DraftOperation{{ID: "review", Kind: "add", Card: &StudyObject{ID: "review-" + id, Type: "markdown", Layer: layerID, Title: string(title), Text: q.Text, W: 360, H: 200}}}}
	created, err := createDraftLocked(h, doc, d, id)
	if err != nil {
		return CourseReviewReceipt{}, false, err
	}
	receipt.Status = created.Status
	return receipt, true, nil
}
