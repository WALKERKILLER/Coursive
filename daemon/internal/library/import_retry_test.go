package library

import (
	"context"
	"fmt"
	"path/filepath"
	"strings"
	"testing"

	"github.com/walkerkiller/coursive/daemon/internal/media"
	"github.com/walkerkiller/coursive/daemon/internal/store"
)

type fixtureVideoDuration struct{ media.MediaProvider }

func (fixtureVideoDuration) Duration(context.Context, string, bool) (float64, error) { return 60, nil }

func BenchmarkLocalVideoRetry(b *testing.B) {
	ctx := b.Context()
	root := b.TempDir()
	st, err := store.Open(filepath.Join(root, "library.db"))
	if err != nil {
		b.Fatal(err)
	}
	defer st.Close()
	lib, err := Open(root, st)
	if err != nil {
		b.Fatal(err)
	}
	lib.Boards.Media = fixtureVideoDuration{}
	course, err := lib.CreateLocalCourse(ctx, "topics", "")
	if err != nil {
		b.Fatal(err)
	}
	video, err := lib.ImportLocalVideo(ctx, course.ID, "lesson.mp4", strings.NewReader("mock"))
	if err != nil {
		b.Fatal(err)
	}
	lessons := make([]store.Lecture, 150)
	for i := range lessons {
		lessons[i] = store.Lecture{ID: fmt.Sprintf("later-%d", i), Title: "other", CourseID: course.ID, BeginAt: 100}
	}
	if err := st.UpsertLectures(ctx, lessons); err != nil {
		b.Fatal(err)
	}
	for b.Loop() {
		retry, err := lib.ImportLocalVideo(ctx, course.ID, "lesson.mp4", strings.NewReader("mock"))
		if err != nil || retry.ID != video.ID {
			b.Fatalf("retry changed identity: %s %v", retry.ID, err)
		}
	}
}

type countingDuration struct {
	fixtureVideoDuration
	calls int
}

func (d *countingDuration) Duration(context.Context, string, bool) (float64, error) {
	d.calls++
	return 60, nil
}
func TestVideoRetryUsesPublishedIdentityBeforeProbing(t *testing.T) {
	lib, ctx := newTestLibrary(t)
	d := &countingDuration{}
	lib.Boards.Media = d
	course, err := lib.CreateLocalCourse(ctx, "topics", "")
	if err != nil {
		t.Fatal(err)
	}
	send := func(input string) store.Lecture {
		lesson, err := lib.ImportLocalVideo(ctx, course.ID, "clip.mp4", strings.NewReader(input))
		if err != nil {
			t.Fatal(err)
		}
		return lesson
	}
	first := send("abcd")
	if retry := send("abcd"); retry.ID != first.ID || d.calls != 1 {
		t.Errorf("repeat issued %d probes", d.calls)
	}
	if another := send("efgh"); another.ID == first.ID || d.calls != 2 {
		t.Fatalf("different upload did not get an independent probe and lesson: %d", d.calls)
	}
}
