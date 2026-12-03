package library

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"os"
	"sort"
	"strconv"
	"strings"
)

// Binding is published in the same staged directory as the new notebook.
// A page and its primary board share one materials folder.
type canvasFolderBinding struct {
	Parent string `json:"parent,omitempty"`
	Nonce  string `json:"nonce,omitempty"`
	Course string `json:"course,omitempty"`
}

func boundNotebookID(domain, owner, nonce string) string {
	sum := sha256.Sum256([]byte("coursive/material-folder/v1\x00" + domain + "\x00" + owner + "\x00" + nonce))
	return hex.EncodeToString(sum[:16])
}

func (b canvasFolderBinding) notebookID() string {
	if b.Course != "" {
		return boundNotebookID("course", b.Course, strconv.Itoa(studyDocumentVersion))
	}
	if b.Parent != "" {
		return boundNotebookID("page", b.Parent, b.Nonce)
	}
	return ""
}

func readFolderBinding(h CanvasHandle) (canvasFolderBinding, error) {
	var b canvasFolderBinding
	err := readCanvasJSON(h.Root, h.Dir+"/canvas-folder.json", &b)
	if errors.Is(err, os.ErrNotExist) {
		return b, nil
	}
	if err != nil {
		return b, err
	}
	if h.Kind != "notebook" || b.notebookID() != h.meta.ID {
		return b, ErrStudyInvalid
	}
	if b.Course != "" {
		if b.Parent != "" || b.Nonce != "" {
			return b, ErrStudyInvalid
		}
	} else if !strings.HasPrefix(b.Parent, "nb:") && !strings.HasPrefix(b.Parent, "lec:") || !notebookID.MatchString(b.Nonce) {
		return b, ErrStudyInvalid
	}
	return b, nil
}

// Returns the primary canvas and its binding. The caller closes the handle.
func (l *Library) folderOwner(ctx context.Context, id string) (CanvasHandle, canvasFolderBinding, error) {
	h, err := l.resolveCanvas(ctx, id)
	if err != nil {
		return h, canvasFolderBinding{}, err
	}
	b, err := readFolderBinding(h)
	if err == nil && b.Parent != "" {
		h.Root.Close()
		h, err = l.resolveCanvas(ctx, b.Parent)
		if err != nil {
			return h, canvasFolderBinding{}, err
		}
		b, err = readFolderBinding(h)
		if err == nil && b.Parent != "" {
			err = ErrStudyInvalid
		}
	}
	if err != nil {
		h.Root.Close()
		return CanvasHandle{}, b, err
	}
	return h, b, nil
}

type CanvasTab struct {
	ID    string `json:"id"`
	Title string `json:"title"`
}

type CanvasTabList struct {
	Owner string      `json:"owner_canvas_id"`
	Tabs  []CanvasTab `json:"tabs"`
}

func (l *Library) CanvasTabs(ctx context.Context, id string) (CanvasTabList, error) {
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
	var out CanvasTabList
	h, _, err := l.folderOwner(ctx, id)
	if err != nil {
		return out, err
	}
	defer h.Root.Close()
	return l.tabsOf(h, false)
}

func (l *Library) tabsOf(h CanvasHandle, includeRetired bool) (CanvasTabList, error) {
	out := CanvasTabList{Owner: h.CanonicalID, Tabs: []CanvasTab{{ID: h.CanonicalID, Title: h.meta.Title}}}
	if !includeRetired {
		if _, err := h.document(); err != nil {
			return out, err
		}
	}
	notes, err := l.notebooks("", func(child CanvasHandle) (bool, error) {
		b, err := readFolderBinding(child)
		if err != nil || b.Parent != out.Owner {
			return false, err
		}
		if includeRetired {
			return true, nil
		}
		return readableNotebook(child)
	})
	if err != nil {
		return out, err
	}
	sort.Slice(notes, func(i, j int) bool {
		return notes[i].CreatedAt < notes[j].CreatedAt || notes[i].CreatedAt == notes[j].CreatedAt && notes[i].ID < notes[j].ID
	})
	for _, n := range notes {
		out.Tabs = append(out.Tabs, CanvasTab{ID: "nb:" + n.ID, Title: n.Title})
	}
	return out, nil
}

func (l *Library) CreateCanvasTab(ctx context.Context, id, title string) (CanvasTab, error) {
	l.studyMu.Lock()
	h, _, err := l.folderOwner(ctx, id)
	l.studyMu.Unlock()
	if err != nil {
		return CanvasTab{}, err
	}
	h.Root.Close()
	n, err := l.createBoundNotebook(ctx, title, h.meta.PackIDs, nil, canvasFolderBinding{Parent: h.CanonicalID, Nonce: studyID()})
	return CanvasTab{ID: "nb:" + n.ID, Title: n.Title}, err
}

// A stable per-course identity also converges when two devices first open a
// course offline. A colliding ordinary notebook remains user-owned.
func (l *Library) CourseCanvasHome(ctx context.Context, course string) (CanvasTab, error) {
	c, err := l.Store.Course(ctx, course)
	if err != nil {
		return CanvasTab{}, err
	}
	b := canvasFolderBinding{Course: course}
	id := "nb:" + b.notebookID()
	existing := func() (CanvasTab, error) {
		l.studyMu.Lock()
		defer l.studyMu.Unlock()
		h, err := l.resolveCanvas(ctx, id)
		if err != nil {
			return CanvasTab{}, err
		}
		defer h.Root.Close()
		found, err := readFolderBinding(h)
		if err != nil {
			return CanvasTab{}, err
		}
		if found != b {
			return CanvasTab{}, ErrStudyConflict
		}
		if _, err := h.document(); err != nil {
			return CanvasTab{}, err
		}
		return CanvasTab{ID: id, Title: h.meta.Title}, nil
	}
	if tab, err := existing(); !errors.Is(err, os.ErrNotExist) {
		return tab, err
	}
	n, err := l.createBoundNotebook(ctx, c.Title, []string{course}, nil, b)
	if errors.Is(err, ErrStudyConflict) {
		return existing()
	}
	return CanvasTab{ID: id, Title: n.Title}, err
}
