package canvas

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"os"
	"path"
	"slices"
	"strings"

	"github.com/walkerkiller/coursive/daemon/internal/spaces"
	"github.com/walkerkiller/coursive/daemon/internal/store"
)

// canvasCourses returns the courses whose materials a canvas may use. A lecture
// canvas belongs to its lecture's course. Any other canvas uses the courses it is
// linked to, which may be none.
func (l *Service) canvasCourses(ctx context.Context, id string) ([]string, error) {
	if !IsStandalone(ctx, id) {
		lec, e := l.Store.Lecture(ctx, id)
		if e != nil {
			return nil, e
		}
		return []string{lec.CourseID}, nil
	}
	g := l.Native.Snapshot()
	b, ok := g.Canvases[id]
	if !ok {
		return nil, os.ErrNotExist
	}
	return canvasPacks(g, b), nil
}

// linkedCourses is canvasCourses for operations that need at least one course.
func (l *Service) linkedCourses(ctx context.Context, id string) ([]string, error) {
	courses, e := l.canvasCourses(ctx, id)
	if e == nil && len(courses) == 0 {
		e = fmt.Errorf("%w：画布没有关联课程", ErrStudyInvalid)
	}
	return courses, e
}

// courseFile checks that rel names a file inside one of the courses and returns
// its current path.
func (l *Service) courseFile(ctx context.Context, courses []string, rel string) (string, error) {
	if path.Clean(rel) != rel || strings.Contains(rel, "\\") {
		return "", ErrStudyInvalid
	}
	for _, part := range strings.Split(rel, "/") {
		if strings.HasPrefix(part, ".") {
			return "", ErrStudyInvalid
		}
	}
	for _, id := range courses {
		course, e := l.Store.Course(ctx, id)
		if errors.Is(e, sql.ErrNoRows) {
			continue
		}
		if e != nil {
			return "", e
		}
		if course.Dir == "" || !strings.HasPrefix(rel, course.Dir+"/") {
			continue
		}
		if now := l.courses.CurrentCoursewarePath(ctx, rel); HasCleanCoursePath(course, now) {
			return now, nil
		}
	}
	return "", ErrStudyInvalid
}

type courseReference struct{ kind, value string }

// courseReferences lists every course file, lecture and note a document names.
func courseReferences(d StudyDocument) []courseReference {
	var out []courseReference
	add := func(kind, value string) {
		if value != "" {
			out = append(out, courseReference{kind, value})
		}
	}
	for _, o := range d.Objects {
		if o.Generation == "linked-note" {
			add("note", o.DocumentID)
		}
		add("file", o.OriginalPath)
		add("lecture", o.SourceLectureID)
		for _, a := range o.Sources {
			add("file", a.OriginalPath)
			add("lecture", a.SourceLectureID)
		}
	}
	return out
}

// checkCourseReferences limits what an unbound canvas may newly name to its
// linked courses. References already on the canvas stay valid, so unlinking a
// course never blocks a save.
func (l *Service) checkCourseReferences(ctx context.Context, board spaces.Canvas, old, next StudyDocument) error {
	for _, o := range next.Objects {
		for _, a := range o.Sources {
			if a.WorkspaceID != "" && a.WorkspaceID != board.ID {
				return ErrStudyInvalid
			}
		}
	}
	known := map[courseReference]bool{}
	for _, ref := range courseReferences(old) {
		known[ref] = true
	}
	courses := canvasPacks(l.Native.Snapshot(), board)
	for _, ref := range courseReferences(next) {
		if known[ref] {
			continue
		}
		known[ref] = true
		course, e := "", error(nil)
		switch ref.kind {
		case "file":
			if _, e = l.courseFile(ctx, courses, ref.value); e != nil {
				return e
			}
			continue
		case "lecture":
			var v store.Lecture
			v, e = l.Store.Lecture(ctx, ref.value)
			course = v.CourseID
		case "note":
			var v store.Note
			v, e = l.Store.Note(ctx, ref.value)
			course = v.CourseID
		}
		if e != nil && !errors.Is(e, sql.ErrNoRows) {
			return e
		}
		if course == "" || !slices.Contains(courses, course) {
			return fmt.Errorf("%w：画布没有关联这份资料的课程", ErrStudyInvalid)
		}
	}
	return nil
}
