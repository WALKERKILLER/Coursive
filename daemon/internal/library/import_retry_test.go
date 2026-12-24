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
