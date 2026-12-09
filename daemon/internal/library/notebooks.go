package library

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"os"
	"regexp"
	"slices"
	"strings"

	"github.com/walkerkiller/coursive/daemon/internal/canvasfiles"
	"github.com/walkerkiller/coursive/daemon/internal/filecommit"
)

// Notebook requests carry their scope through context resolution and media jobs.
// A lecture with the same identifier still resolves through the lecture catalog.
type notebookContextKey struct{}

func WithNotebook(ctx context.Context, id string) context.Context {
	return context.WithValue(ctx, notebookContextKey{}, id)
}
func InNotebook(ctx context.Context, id string) bool {
	v, ok := ctx.Value(notebookContextKey{}).(string)
	return ok && id != "" && v == id
}

// Notebook identifies an independently opened vector canvas. CourseID is optional.
type Notebook struct {
	SchemaVersion int      `json:"schemaVersion,omitempty"`
	ID            string   `json:"id"`
	Title         string   `json:"title"`
	CourseID      string   `json:"course_id"`
	PackIDs       []string `json:"pack_ids,omitempty"`
	Pinned        bool     `json:"pinned,omitempty"`
	UpdatedAt     int64    `json:"updated_at,omitempty"`
}

var notebookID = regexp.MustCompile("^[0-9a-f]{32}$")

func readNotebook(root *os.Root, id string) (Notebook, error) {
	var n Notebook
	if !notebookID.MatchString(id) {
		return n, ErrStudyInvalid
	}
	dir := "notebooks/" + id
	if err := checkedStudyDir(root, dir, false); err != nil {
		return n, err
	}
	f, err := root.OpenFile(dir+"/notebook.json", os.O_RDONLY, 0)
	if err != nil {
		return n, err
	}
	defer f.Close()
	if err = json.NewDecoder(io.LimitReader(f, 64<<10)).Decode(&n); err != nil {
		return n, err
	}
	if n.ID != id {
		return n, ErrStudyInvalid
	}
	if n.CourseID != "" && !slices.Contains(n.PackIDs, n.CourseID) {
		n.PackIDs = append([]string{n.CourseID}, n.PackIDs...)
	}
	return n, nil
}

func (l *Library) CreateNotebook(ctx context.Context, title, courseID string) (Notebook, error) {
	var packs []string
	if courseID != "" {
		packs = []string{courseID}
	}
	return l.createNotebook(ctx, title, packs)
}

func (l *Library) createNotebook(ctx context.Context, title string, packs []string) (Notebook, error) {
	return l.createNotebookID(ctx, studyID(), title, packs)
}
func (l *Library) createNotebookID(ctx context.Context, id, title string, packs []string) (Notebook, error) {
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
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
	if old, e := readNotebook(r, id); e == nil {
		if old.Title != n.Title || !slices.Equal(old.PackIDs, packs) {
			return n, ErrStudyConflict
		}
		return old, nil
	} else if !errors.Is(e, os.ErrNotExist) {
		return n, e
	}
	dir := "notebooks/" + n.ID
	if err = checkedStudyDir(r, dir, true); err != nil {
		return n, err
	}
	d := emptyStudy()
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
	defer board.Close()
	if _, err = canvasfiles.SaveCurrent(board, "", b); err != nil {
		return n, err
	}
	n.SchemaVersion = canvasfiles.SchemaVersion
	meta, err := json.Marshal(n)
	if err != nil {
		return n, err
	}
	return n, filecommit.PrivateBytes(r, dir+"/notebook.json", meta)
}

func (l *Library) Notebooks(courseID string) ([]Notebook, error) {
	out := []Notebook{}
	r, err := os.OpenRoot(l.Root)
	if err != nil {
		return nil, err
	}
	defer r.Close()
	f, err := r.Open("notebooks")
	if errors.Is(err, os.ErrNotExist) {
		return out, nil
	}
	if err != nil {
		return nil, err
	}
	defer f.Close()
	entries, err := f.ReadDir(-1)
	if err != nil {
		return nil, err
	}
	for _, entry := range entries {
		if !entry.IsDir() || !notebookID.MatchString(entry.Name()) {
			continue
		}
		n, e := readNotebook(r, entry.Name())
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
	return out, nil
}

func (l *Library) NotebookCanvas(ctx context.Context, id string, next *StudyDocument) (StudyDocument, error) {
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
	r, dir, e := l.notebookRoot(id)
	if e != nil {
		return StudyDocument{}, e
	}
	defer r.Close()
	if _, e = r.Lstat(dir + "/" + canvasfiles.Directory); errors.Is(e, os.ErrNotExist) {
		_, e = r.Lstat(dir + "/" + legacyStudyFile)
	}
	if e != nil {
		return StudyDocument{}, e
	}
	if next == nil {
		return readStudy(r, dir)
	}
	return l.saveStudy(ctx, r, dir, "", *next)
}

func (l *Library) notebookRoot(id string) (*os.Root, string, error) {
	r, e := os.OpenRoot(l.Root)
	if e != nil {
		return nil, "", e
	}
	if _, e = readNotebook(r, id); e != nil {
		r.Close()
		return nil, "", e
	}
	return r, "notebooks/" + id, nil
}
