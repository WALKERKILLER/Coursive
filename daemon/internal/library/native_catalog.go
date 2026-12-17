package library

import (
	"context"
	"encoding/json"
	"errors"
	"os"
	"slices"
	"strings"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/canvas"
	"github.com/walkerkiller/coursive/daemon/internal/spaces"
	"github.com/walkerkiller/coursive/daemon/internal/store"
)

func (l *Library) courseSpace(ctx context.Context, c store.Course) (spaces.Space, error) {
	g := l.Native.Snapshot()
	s, ok := g.Course(c.ID)
	if !ok {
		var err error
		s = g.Format.NewSpace("course:"+c.ID, c.Title)
		s.Capabilities = []string{"course", "schedule"}
		c.Dir = s.Dir()
		s.Course, err = json.Marshal(c)
		if err != nil {
			return spaces.Space{}, err
		}
		s.Sources = []spaces.Source{{CourseID: c.ID, Provider: c.Source, Metadata: s.Course}}
		root, err := os.OpenRoot(l.Root)
		if err != nil {
			return spaces.Space{}, err
		}
		defer root.Close()
		s, err = l.Native.AddSpace(root, s)
		if err != nil {
			return spaces.Space{}, err
		}
	}
	return s, l.Store.SetCourseDir(ctx, c.ID, s.Dir())
}

func (l *Library) sourceCanvas(ctx context.Context, s spaces.Space, c store.Course, x store.Lecture) (spaces.Canvas, error) {
	g := l.Native.Snapshot()
	b, ok := g.Lecture(x.ID)
	if ok {
		if b.SpaceID != s.ID {
			return b, ErrStudyConflict
		}
		dir := b.SourceDir(s)
		root, e := os.OpenRoot(l.Root)
		if e != nil {
			return b, e
		}
		defer root.Close()
		if e = canvas.CheckedLibraryDir(root, dir, true); e != nil {
			return b, e
		}
		return b, l.Store.SetLectureDir(ctx, x.ID, dir)
	}
	id := spaces.Key(g.Format.LibraryID, "lecture-canvas", x.ID)
	b = g.Format.NewCanvas(s, id, x.Title)
	b.Created = time.Now().Unix()
	b.Updated = b.Created
	x.Dir = b.SourceDir(s)
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return b, err
	}
	defer root.Close()
	m := newLectureManifest(c, x, nil)
	raw, err := json.Marshal(m)
	if err != nil {
		return b, err
	}
	if err = l.Native.PublishCanvas(root, b, ""); err != nil {
		if !errors.Is(err, os.ErrExist) || g.Canvases[id].SpaceID != s.ID {
			return b, err
		}
		b = g.Canvases[id]
	}
	if err = l.Native.UpdateSpace(root, s.ID, func(s *spaces.Space) error {
		s.Sources = append(s.Sources, spaces.Source{CourseID: c.ID, LectureID: x.ID, CanvasID: b.ID, Provider: c.Source, Metadata: raw})
		return nil
	}); err != nil {
		return b, err
	}
	if err = spaces.Write(root, x.Dir+"/lecture.json", m); err != nil {
		return b, err
	}
	return b, l.Store.SetLectureDir(ctx, x.ID, x.Dir)
}

func (l *Library) CanvasForLecture(ctx context.Context, id string) (string, error) {
	g := l.Native.Snapshot()
	if b, ok := g.Lecture(id); ok {
		return b.ID, nil
	}
	if _, _, _, err := l.EnsureLecture(ctx, id); err != nil {
		return "", err
	}
	b, ok := l.Native.Snapshot().Lecture(id)
	if !ok {
		return "", os.ErrNotExist
	}
	return b.ID, nil
}

// ResolveCanvas resolves external course associations solely from persisted
// metadata. An unbound canvas uses its complete opaque ID as its lookup key.
func (l *Library) ResolveCanvas(id string) (kind, raw string, err error) {
	if id == "" || len(id) > 1024 || strings.ContainsAny(id, "\x00\r\n") {
		return "", "", ErrStudyInvalid
	}
	g := l.Native.Snapshot()
	b, ok := g.Canvases[id]
	if !ok {
		return "", "", os.ErrNotExist
	}
	if src, ok := g.Source(b); ok {
		return "lecture", src.LectureID, nil
	}
	return "notebook", b.ID, nil
}

func canvasPacks(g *spaces.Graph, b spaces.Canvas) []string {
	if b.PackIDs != nil {
		return slices.Clone(*b.PackIDs)
	}
	ids := []string{}
	for _, sid := range append([]string{b.SpaceID}, b.LinkedSpaces...) {
		s := g.Spaces[sid]
		if len(s.Course) == 0 {
			continue
		}
		for _, src := range s.Sources {
			if src.LectureID == "" && !slices.Contains(ids, src.CourseID) {
				ids = append(ids, src.CourseID)
			}
		}
	}
	return ids
}
func (l *Library) canvasRefLocked(ctx context.Context, root *os.Root, id string) (canvasRef, error) {
	if err := ctx.Err(); err != nil {
		return canvasRef{}, err
	}
	g := l.Native.Snapshot()
	b, ok := g.Canvases[id]
	if !ok {
		return canvasRef{}, os.ErrNotExist
	}
	s := g.Spaces[b.SpaceID]
	ref := canvasRef{id: b.ID, space: s.ID, kind: "notebook", raw: b.ID, dir: b.Dir(s), title: b.Title, packs: canvasPacks(g, b), pinned: b.Pinned, metaUpdated: b.Updated}
	if len(ref.packs) > 0 {
		ref.course = ref.packs[0]
	}
	if src, ok := g.Source(b); ok {
		ref.kind, ref.raw, ref.course = "lecture", src.LectureID, src.CourseID
	}
	if err := canvas.CheckedStudyDir(root, ref.dir, false); err != nil {
		return canvasRef{}, err
	}
	var check spaces.Canvas
	if err := spaces.Read(root, ref.dir+"/canvas.json", &check); err != nil {
		return canvasRef{}, err
	}
	if check.ID != id || check.SpaceID != s.ID || check.Key != b.Key {
		return canvasRef{}, ErrStudyConflict
	}
	return ref, nil
}

func (l *Library) linkCourses(ctx context.Context, packs []string) ([]string, error) {
	var out []string
	for _, id := range packs {
		s, ok := l.Native.Snapshot().Course(id)
		if !ok {
			if _, err := l.EnsureCourse(ctx, id); err != nil {
				return nil, err
			}
			s, ok = l.Native.Snapshot().Course(id)
			if !ok {
				return nil, ErrStudyInvalid
			}
		}
		if !slices.Contains(out, s.ID) {
			out = append(out, s.ID)
		}
	}
	return out, nil
}
