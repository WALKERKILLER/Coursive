package library

import (
	"errors"
	"os"
	"testing"

	"github.com/walkerkiller/coursive/daemon/internal/canvas"
	"github.com/walkerkiller/coursive/daemon/internal/store"
)

func TestLinkedCanvasUsesItsCourses(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := t.Context()
	for _, e := range []error{
		l.Store.UpsertCourse(ctx, store.Course{ID: "math", Title: "数学"}),
		l.Store.UpsertLectures(ctx, []store.Lecture{{ID: "two", CourseID: "math", Title: "极限"}}),
		l.Store.PutNote(ctx, store.Note{ID: "n1", CourseID: "os", LectureID: "one", Title: "笔记", Body: "页表笔记正文"}),
	} {
		if e != nil {
			t.Fatal(e)
		}
	}
	if _, _, _, e := l.EnsureLecture(ctx, "two"); e != nil {
		t.Fatal(e)
	}
	write := func(lecture, name, body string) string {
		t.Helper()
		lec, e := l.Store.Lecture(ctx, lecture)
		if e != nil {
			t.Fatal(e)
		}
		rel := lec.Dir + "/" + name
		if e = os.WriteFile(l.Abs(rel), []byte(body), 0o600); e != nil {
			t.Fatal(e)
		}
		return rel
	}
	text, clip := write("one", "cache.txt", "缓存一致性证据"), write("one", "clip.mp4", "video")
	foreign := write("two", "limit.txt", "极限证据")

	nb, e := l.CreateCanvas(ctx, "专题", nil)
	if e != nil {
		t.Fatal(e)
	}
	scoped := canvas.StandaloneContext(ctx, nb.ID)
	link := func(courses ...string) {
		t.Helper()
		if _, e := l.PatchCanvas(ctx, nb.ID, canvas.CanvasPatch{PackIDs: &courses}); e != nil {
			t.Fatal(e)
		}
	}
	if _, e = l.SearchStudyCourseSources(scoped, nb.ID, "缓存"); !errors.Is(e, canvas.ErrStudyInvalid) {
		t.Fatal("a canvas without a course searched one", e)
	}

	link("os")
	hits, e := l.SearchStudyCourseSources(scoped, nb.ID, "缓存一致性")
	if e != nil || len(hits) == 0 || hits[0].Path != text {
		t.Fatal(hits, e)
	}
	read, e := l.ReadStudyCourseSource(scoped, nb.ID, canvas.StudySourceRead{Source: canvas.StudyCourseSource{Path: text}})
	if e != nil || read.Text != "缓存一致性证据" {
		t.Fatal(read, e)
	}
	if _, e = l.ReadStudyCourseSource(scoped, nb.ID, canvas.StudySourceRead{Source: canvas.StudyCourseSource{Path: foreign}}); !errors.Is(e, canvas.ErrStudyInvalid) {
		t.Fatal("read another course", e)
	}
	c, e := l.StudyConversation(scoped, nb.ID, "chat", nil)
	if e != nil {
		t.Fatal(e)
	}
	c.Version, c.ContextScope = 2, "course"
	if _, e = l.StudyConversation(scoped, nb.ID, "chat", &c); e != nil {
		t.Fatal(e)
	}

	doc, e := l.NotebookCanvas(ctx, nb.ID, nil)
	if e != nil {
		t.Fatal(e)
	}
	place := func(rel string) {
		t.Helper()
		out, e := l.ImportStudyMaterial(scoped, nb.ID, rel)
		if e != nil {
			t.Fatal(rel, e)
		}
		doc.Objects = append(doc.Objects, out.Objects...)
	}
	place(text)
	place(clip)
	doc.Objects = append(doc.Objects, canvas.StudyObject{ID: "linked", Type: "text", Generation: "linked-note", DocumentID: "n1", Layer: "main", W: 200, H: 100})
	if doc, e = l.NotebookCanvas(ctx, nb.ID, &doc); e != nil {
		t.Fatal(e)
	}
	video := doc.Objects[1]
	f, e := l.StudyVideoSource(scoped, nb.ID, video.ID)
	if e != nil {
		t.Fatal(e)
	}
	f.Close()
	seen, e := l.StudyContext(scoped, nb.ID, canvas.StudyContextRequest{Revision: doc.Revision, Objects: []string{"linked"}})
	if e != nil || len(seen.Sources) != 1 || seen.Sources[0].Text != "页表笔记正文" {
		t.Fatal(seen, e)
	}
	bad := doc
	bad.Objects = append(append([]canvas.StudyObject{}, doc.Objects...), canvas.StudyObject{ID: "far", Type: "text", Layer: "main", W: 200, H: 100, OriginalPath: foreign})
	if _, e = l.NotebookCanvas(ctx, nb.ID, &bad); !errors.Is(e, canvas.ErrStudyInvalid) {
		t.Fatal("saved a card from another course", e)
	}

	// Unlinking stops access to the files and never blocks an edit.
	link()
	if doc, e = l.NotebookCanvas(ctx, nb.ID, nil); e != nil {
		t.Fatal(e)
	}
	doc.Objects[0].X += 40
	if _, e = l.NotebookCanvas(ctx, nb.ID, &doc); e != nil {
		t.Fatal("unlinking blocked a save", e)
	}
	if f, e = l.StudyVideoSource(scoped, nb.ID, video.ID); e == nil {
		f.Close()
		t.Fatal("read a file of an unlinked course")
	}

	link("math", "os")
	if hits, e = l.SearchStudyCourseSources(scoped, nb.ID, "证据"); e != nil || len(hits) < 2 {
		t.Fatal("search skipped a linked course", hits, e)
	}
}
