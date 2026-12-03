package library

import (
	"context"
	"encoding/json"
	"errors"
	"os"
	"regexp"
	"slices"
	"strings"
	"time"
)

// Notebook identifies an independently opened vector canvas. CourseID is optional.
type Notebook struct {
	SchemaVersion int      `json:"schema_version,omitempty"`
	PackIDs       []string `json:"pack_ids"`
	Pinned        bool     `json:"pinned"`
	CreatedAt     int64    `json:"created_at,omitempty"`
	UpdatedAt     int64    `json:"updated_at,omitempty"`
	LastOpenedAt  int64    `json:"last_opened_at,omitempty"`
	ID            string   `json:"id"`
	Title         string   `json:"title"`
	CourseID      string   `json:"course_id"`
}

func emptyNotebook() StudyDocument {
	d := emptyStudy("")
	d.Camera.Z = 1
	d.Objects = []StudyObject{}
	return d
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
	if err := readCanvasJSON(root, dir+"/notebook.json", &n); err != nil {
		return n, err
	}
	if n.ID != id || n.SchemaVersion < 0 || n.SchemaVersion > 2 {
		return n, ErrStudyInvalid
	}
	if n.PackIDs == nil {
		n.PackIDs = []string{}
		if n.CourseID != "" {
			n.PackIDs = append(n.PackIDs, n.CourseID)
		}
	}
	if !validPackIDs(n.PackIDs) {
		return n, ErrStudyInvalid
	}
	return n, nil
}

func (l *Library) CreateNotebook(ctx context.Context, title, courseID string) (Notebook, error) {
	packs := []string{}
	if courseID != "" {
		packs = append(packs, courseID)
	}
	return l.createNotebook(ctx, title, packs, nil)
}
func (l *Library) createNotebook(ctx context.Context, title string, packs, files []string) (Notebook, error) {
	return l.createBoundNotebook(ctx, title, packs, files, canvasFolderBinding{})
}

func (l *Library) createBoundNotebook(ctx context.Context, title string, packs, files []string, binding canvasFolderBinding) (Notebook, error) {
	now := time.Now().Unix()
	n := Notebook{SchemaVersion: 2, ID: studyID(), Title: strings.TrimSpace(title), CreatedAt: now, UpdatedAt: now, LastOpenedAt: now}
	if id := binding.notebookID(); id != "" {
		n.ID = id
	}
	if n.Title == "" || len(n.Title) > 512 {
		return n, ErrStudyInvalid
	}
	if err := l.setCanvasPacks(ctx, &n, packs); err != nil {
		return n, err
	}
	r, err := os.OpenRoot(l.Root)
	if err != nil {
		return n, err
	}
	defer r.Close()
	dir := "notebooks/" + n.ID
	stage := "notebooks/.create-" + studyID()
	if err = checkedStudyDir(r, stage, true); err != nil {
		return n, err
	}
	defer r.RemoveAll(stage)
	cards, err := l.prepareCanvasFiles(ctx, r, stage, packs, files)
	if err != nil {
		return n, err
	}
	d := emptyNotebook()
	d.Objects = cards
	if err = validateStudy(d, r, stage); err != nil {
		return n, err
	}
	relocateCanvasAssets(d.Objects, stage, dir)
	b, err := json.Marshal(d)
	if err != nil {
		return n, err
	}
	if err = writeStudyBytes(r, stage+"/study-canvas.json", b); err != nil {
		return n, err
	}
	meta, err := json.Marshal(n)
	if err != nil {
		return n, err
	}
	if err = writeStudyBytes(r, stage+"/notebook.json", meta); err != nil {
		return n, err
	}
	if binding != (canvasFolderBinding{}) {
		raw, err := json.Marshal(binding)
		if err != nil {
			return n, err
		}
		if err = writeStudyBytes(r, stage+"/canvas-folder.json", raw); err != nil {
			return n, err
		}
	}
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
	if binding.Parent != "" {
		parent, _, err := l.folderOwner(ctx, binding.Parent)
		if err != nil {
			return n, err
		}
		parent.Root.Close()
		if parent.CanonicalID != binding.Parent {
			return n, ErrStudyInvalid
		}
	}
	if _, err = r.Lstat(dir); !errors.Is(err, os.ErrNotExist) {
		if err == nil {
			err = ErrStudyConflict
		}
		return n, err
	}
	if err = r.Rename(stage, dir); err != nil {
		return n, err
	}
	l.refreshCanvasIndex(ctx, CanvasHandle{CanonicalID: "nb:" + n.ID, Kind: "notebook", Root: r, Dir: dir, meta: n}, d)
	return n, nil
}

func readableNotebook(h CanvasHandle) (bool, error) {
	_, err := h.document()
	return err == nil, err
}

func (l *Library) notebooks(courseID string, include func(CanvasHandle) (bool, error)) ([]Notebook, error) {
	out := []Notebook{}
	r, err := os.OpenRoot(l.Root)
	if err != nil {
		return nil, err
	}
	defer r.Close()
	st, err := r.Lstat("notebooks")
	if errors.Is(err, os.ErrNotExist) {
		return out, nil
	}
	if err != nil {
		return nil, err
	}
	if !st.IsDir() {
		return nil, ErrStudyInvalid
	}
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
		if unavailableCanvasEntry(e) {
			continue
		}
		if e != nil {
			return nil, e
		}
		if courseID != "" && !slices.Contains(n.PackIDs, courseID) {
			continue
		}
		if include != nil {
			h := CanvasHandle{CanonicalID: "nb:" + n.ID, Kind: "notebook", Root: r, Dir: "notebooks/" + n.ID, meta: n}
			ok, err := include(h)
			if unavailableCanvasEntry(err) {
				continue
			}
			if err != nil {
				return nil, err
			}
			if !ok {
				continue
			}
		}
		out = append(out, n)
	}
	return out, nil
}
