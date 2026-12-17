// Package export projects read-only sources into portable formats.
package export

import (
	"context"
	"os"
	"sync"

	"github.com/walkerkiller/coursive/daemon/internal/spaces"
	"github.com/walkerkiller/coursive/daemon/internal/store"
)

type Service struct {
	Root, Untitled   string
	Store            *store.Store
	Native           *spaces.Catalog
	Publication      *sync.Mutex
	Abs              func(string) string
	Courseware       func(context.Context, string) ([]store.Asset, error)
	SpaceCourse      func(string) (string, bool)
	LectureDirName   func(store.Lecture) string
	RenderTranscript func(store.Course, store.Lecture, []store.Segment, string) ([]byte, []byte)
	HasCanvas        func(*os.Root, string) (bool, error)
}
