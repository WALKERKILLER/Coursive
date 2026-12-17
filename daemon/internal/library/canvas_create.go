package library

import (
	"context"
	"encoding/json"
	"errors"
	"github.com/walkerkiller/coursive/daemon/internal/vault"
	"os"
	"path"
	"slices"
	"sort"
	"strings"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/canvas"
	"github.com/walkerkiller/coursive/daemon/internal/canvasfiles"
)

func (l *Library) readNotebook(root *os.Root, id string) (Notebook, error) {
	ref, e := l.canvasRefLocked(context.Background(), root, id)
	if e != nil {
		return Notebook{}, e
	}
	if ref.kind != "notebook" {
		return Notebook{}, ErrStudyInvalid
	}
	return Notebook{ID: id, Title: ref.title, CourseID: ref.course, PackIDs: ref.packs, Pinned: ref.pinned, UpdatedAt: ref.metaUpdated, SchemaVersion: canvasfiles.SchemaVersion}, nil
}

func (l *Library) CreateNotebook(ctx context.Context, title, courseID string) (Notebook, error) {
	var packs []string
	if courseID != "" {
		packs = []string{courseID}
	}
	return l.createNotebook(ctx, title, packs)
}

func (l *Library) createNotebook(ctx context.Context, title string, packs []string) (Notebook, error) {
	return l.createNotebookID(ctx, canvas.StudyID(), title, packs)
}
func (l *Library) createNotebookID(ctx context.Context, id, title string, packs []string) (Notebook, error) {
	l.entities.Lock()
	defer l.entities.Unlock()
	title = strings.TrimSpace(title)
	n := Notebook{ID: id, Title: title, PackIDs: packs}
	if len(packs) > 0 {
		n.CourseID = packs[0]
	}
	if title == "" || len(title) > 512 {
		return n, ErrStudyInvalid
	}
	if err := l.validateCanvasCourses(ctx, packs); err != nil {
		return n, err
	}
	r, err := os.OpenRoot(l.Root)
	if err != nil {
		return n, err
	}
	defer r.Close()
	if old, e := l.readNotebook(r, id); e == nil {
		if old.Title != n.Title || !slices.Equal(old.PackIDs, packs) {
			return n, ErrStudyConflict
		}
		return old, nil
	} else if !errors.Is(e, os.ErrNotExist) {
		return n, e
	}
	links, err := l.linkCourses(ctx, packs)
	if err != nil {
		return n, err
	}
	g := l.Native.Snapshot()
	owner := g.Personal()
	if len(links) > 0 {
		owner = g.Spaces[links[0]]
		links = links[1:]
	}
	c := g.Format.NewCanvas(owner, id, title)
	c.LinkedSpaces = links
	selected := slices.Clone(packs)
	c.PackIDs = &selected
	c.Created = time.Now().Unix()
	c.Updated = c.Created
	n.UpdatedAt = c.Updated
	dir := path.Dir(c.Dir(owner)) + "/.new-" + canvas.StudyID()
	if err = canvas.CheckedStudyDir(r, dir, true); err != nil {
		return n, err
	}
	defer vault.At(r).RemoveAll(dir)
	d := canvas.EmptyStudy()
	d.Objects = []StudyObject{}
	d.Camera.Z = 1
	b, err := json.Marshal(d)
	if err != nil {
		return n, err
	}
	board, err := r.OpenRoot(dir)
	if err != nil {
		return n, err
	}
	_, err = canvasfiles.SaveCurrent(board, "", b)
	board.Close()
	if err != nil {
		return n, err
	}
	n.SchemaVersion = canvasfiles.SchemaVersion
	return n, l.Native.PublishCanvas(r, c, dir)
}

func (l *Library) Notebooks(courseID string) ([]Notebook, error) {
	out := []Notebook{}
	r, err := os.OpenRoot(l.Root)
	if err != nil {
		return nil, err
	}
	defer r.Close()
	g := l.Native.Snapshot()
	for _, b := range g.Canvases {
		if _, ok := g.Source(b); ok {
			continue
		}
		n, e := l.readNotebook(r, b.ID)
		if errors.Is(e, os.ErrNotExist) {
			continue
		}
		if e != nil {
			return nil, e
		}
		if courseID == "" || slices.Contains(n.PackIDs, courseID) {
			out = append(out, n)
		}
	}
	sort.Slice(out, func(i, j int) bool { return out[i].ID < out[j].ID })
	return out, nil
}

func (l *Library) NotebookCanvas(ctx context.Context, id string, next *StudyDocument) (StudyDocument, error) {
	defer l.entities.Acquire(l.boardKey(id))()
	r, dir, e := l.notebookRoot(id)
	if e != nil {
		return StudyDocument{}, e
	}
	defer r.Close()
	_, e = r.Lstat(dir + "/" + canvasfiles.Directory)
	if e != nil {
		return StudyDocument{}, e
	}
	if next == nil {
		d, e := canvas.ReadStudy(r, dir)
		d.Camera.Z = 1
		return d, e
	}
	return l.saveStudy(ctx, r, dir, "", *next)
}

func (l *Library) notebookRoot(id string) (*os.Root, string, error) {
	g := l.Native.Snapshot()
	b, ok := g.Canvases[id]
	if !ok {
		return nil, "", os.ErrNotExist
	}
	if _, bound := g.Source(b); bound {
		return nil, "", ErrStudyInvalid
	}
	return l.boardRoot(b)
}
