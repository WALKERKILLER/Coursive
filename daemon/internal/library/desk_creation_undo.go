package library

import (
	"context"
	"encoding/json"
	"errors"
	"io/fs"
	"os"
	"path"
	"slices"

	"github.com/walkerkiller/coursive/daemon/internal/canvas"
	"github.com/walkerkiller/coursive/daemon/internal/store"
)

func creationFile(kind string) string {
	if kind == "course" {
		return "space.json"
	}
	return kind + ".json"
}
func (l *Library) deskCreationImage(ctx context.Context, root *os.Root, kind, id string) (dir, hash string, err error) {
	var v any
	switch kind {
	case "course":
		c, e := l.Store.Course(ctx, id)
		if e != nil {
			return "", "", e
		}
		c.LocalLectures, c.LectureTotal = 0, 0
		dir, v = c.Dir, c
	case "lecture":
		c, e := l.Store.Lecture(ctx, id)
		if e != nil {
			return "", "", e
		}
		dir, v = c.Dir, c
	case "canvas":
		n, e := l.readNotebook(root, id)
		if e != nil {
			return "", "", e
		}
		g := l.Native.Snapshot()
		b := g.Canvases[id]
		dir, v = b.Dir(g.Spaces[b.SpaceID]), n
	default:
		return "", "", ErrStudyInvalid
	}
	b, e := json.Marshal(v)
	if e != nil {
		return "", "", e
	}
	manifest := creationFile(kind)
	original, e := canvas.ReadCanvasJSON(root, dir+"/"+manifest, 2<<20)
	if e != nil {
		return dir, "", e
	}
	return dir, creationDigest(kind, b, original), nil
}
func (l *Library) DeskCreationImage(ctx context.Context, kind, id string) (string, error) {
	root, e := os.OpenRoot(l.Root)
	if e != nil {
		return "", e
	}
	defer root.Close()
	_, hash, e := l.deskCreationImage(ctx, root, kind, id)
	return hash, e
}

// A generated empty container can be taken out of the live catalog. Its
// entire directory, including originals and study-parts history, is archived.
func (l *Library) UndoDeskCreation(ctx context.Context, kind, id, hash, operation string) (bool, error) {
	if hash == "" || len(operation) != 48 {
		return false, ErrStudyInvalid
	}
	if kind == "canvas" && id != materialHash([]byte(operation))[:32] {
		return false, ErrStudyInvalid
	}
	if kind != "canvas" && id != "local-"+materialHash([]byte(operation))[:24] {
		return false, ErrStudyInvalid
	}
	l.entities.Lock()
	defer l.entities.Unlock()
	l.commits.Lock()
	defer l.commits.Unlock()
	if e := l.recoverMirrors(ctx); e != nil {
		return false, e
	}
	root, e := os.OpenRoot(l.Root)
	if e != nil {
		return false, e
	}
	defer root.Close()
	archive := ".desk-actions/archived/" + operation
	if _, e = root.Lstat(archive); e == nil {
		return true, nil
	} else if !errors.Is(e, os.ErrNotExist) {
		return false, e
	}
	dir, current, e := l.deskCreationImage(ctx, root, kind, id)
	if e != nil {
		return false, e
	}
	if current != hash {
		return false, nil
	}
	if kind == "course" {
		books, e := l.Notebooks(id)
		if e != nil {
			return false, e
		}
		if len(books) > 0 {
			return false, nil
		}
	}
	assetImages := map[string]string{}
	if kind == "canvas" {
		d, e := canvas.ReadStudy(root, dir)
		if e != nil {
			return false, e
		}
		if len(d.Objects)+len(d.PluginObjects)+len(d.Strokes)+len(d.Connections) > 0 {
			return false, nil
		}
		pending, e := pendingDeskDrafts(root, dir, d)
		if e != nil {
			return false, e
		}
		m, e2 := canvas.ReadCanvasMemory(root, dir)
		if e2 != nil {
			return false, e2
		}
		for _, decision := range d.DeskDecisions {
			if decision.State != "undone" {
				continue
			}
			draft, err := canvas.ReadDeskDraft(root, dir, decision.ID)
			if errors.Is(err, os.ErrNotExist) {
				continue
			}
			if err != nil {
				return false, err
			}
			for p, h := range draft.AssetImages {
				assetImages[p] = h
			}
		}
		if pending > 0 || len(m.Cards) > 0 || slices.ContainsFunc(d.DeskDecisions, func(v DeskDecision) bool { return v.State == "accepted" }) {
			return false, nil
		}
	}
	if e = canvas.CheckedLibraryDir(root, ".desk-actions/archived", true); e != nil {
		return false, e
	}
	m := l.beginMirror()
	// Recheck directory contents immediately before the move under the index
	// transaction. Even an unexpected external write is preserved in the archive.
	e = l.Store.ArchiveDeskCreation(ctx, m.token(), kind, id, func(v any) error {
		if c, ok := v.(store.Course); ok {
			c.LocalLectures, c.LectureTotal = 0, 0
			v = c
		}
		if kind != "canvas" {
			b, e := json.Marshal(v)
			if e != nil {
				return e
			}
			raw, e := canvas.ReadCanvasJSON(root, dir+"/"+creationFile(kind), 2<<20)
			if e != nil {
				return e
			}
			if creationDigest(kind, b, raw) != hash {
				return store.ErrDeskCreationInUse
			}
		}
		return untouchedDeskContainer(ctx, root, dir, kind, assetImages)
	}, func() error {
		var err error
		m.catalogCommit, err = l.Native.PrepareDetach(kind, id, m.publishJSON, func(board string) error {
			entries, e := fs.ReadDir(root.FS(), board)
			if e != nil {
				return e
			}
			if len(entries) != 1 || entries[0].Name() != "canvas.json" {
				return store.ErrDeskCreationInUse
			}
			return m.move(root, board, archive+"-board")
		})
		if err != nil {
			return err
		}
		return m.move(root, dir, archive)
	})
	m.finish(ctx, e)
	if errors.Is(e, store.ErrDeskCreationInUse) {
		return false, nil
	}
	return e == nil, e
}

func untouchedDeskContainer(ctx context.Context, root *os.Root, dir, kind string, assetImages map[string]string) error {
	entries, e := fs.ReadDir(root.FS(), dir)
	if e != nil {
		return e
	}
	for _, ent := range entries {
		name := ent.Name()
		switch {
		case name == creationFile(kind):
			if !ent.Type().IsRegular() {
				return store.ErrDeskCreationInUse
			}
		case kind == "canvas" && (name == "study-assets" || name == ".study-cache"):
			// Detached assets can still be the learner's only copy. Keep the
			// notebook accessible when an asset remains outside its live cards.
			rows, err := fs.ReadDir(root.FS(), dir+"/"+name)
			if err != nil {
				return err
			}
			for _, row := range rows {
				p := path.Join(dir, name, row.Name())
				h := assetImages[p]
				if h == "" {
					return store.ErrDeskCreationInUse
				}
				current, e := entryFingerprint(ctx, root, p)
				if e != nil {
					return e
				}
				if current != h {
					return store.ErrDeskCreationInUse
				}
			}
		case kind == "canvas" && slices.Contains([]string{"study-parts", "study-drafts", "study-memory.json"}, name):
			// The caller has checked the live document and its task decisions.
		case kind == "lecture" && name == "lesson-materials" && ent.IsDir():
			bindings, err := fs.ReadDir(root.FS(), dir+"/"+name)
			if err != nil {
				return err
			}
			if len(bindings) > 0 {
				return store.ErrDeskCreationInUse
			}
		case kind == "course" && (name == "canvases" || name == "conversations" || name == "quizzes") && ent.IsDir():
			children, err := fs.ReadDir(root.FS(), dir+"/"+name)
			if err != nil {
				return err
			}
			if len(children) > 0 {
				return store.ErrDeskCreationInUse
			}
		case name == "materials" && ent.IsDir():
			// An unused material tree has only these fixed, empty buckets.
			entries, err := fs.ReadDir(root.FS(), dir+"/materials")
			if err != nil {
				return err
			}
			for _, entry := range entries {
				name := entry.Name()
				if name == materialDirectoryMarker && entry.Type().IsRegular() || name == ".desk-recovery" && entry.IsDir() {
					continue
				}
				if !entry.IsDir() || !slices.Contains([]string{"录像", "课件", "作业与考试"}, name) {
					return store.ErrDeskCreationInUse
				}
				children, err := fs.ReadDir(root.FS(), dir+"/materials/"+name)
				if err != nil {
					return err
				}
				for _, child := range children {
					if child.Name() != materialDirectoryMarker || !child.Type().IsRegular() {
						return store.ErrDeskCreationInUse
					}
				}
			}
		default:
			return store.ErrDeskCreationInUse
		}
	}
	return nil
}

// A Space contains independently undoable child records. Compare the course
// metadata itself, then check child references and files under the transaction.
func creationDigest(kind string, b, raw []byte) string {
	if kind == "course" {
		var owner struct {
			Course   json.RawMessage   `json:"course"`
			Title    string            `json:"title"`
			State    string            `json:"state"`
			Schedule []json.RawMessage `json:"schedule"`
		}
		if json.Unmarshal(raw, &owner) != nil {
			return ""
		}
		raw, _ = json.Marshal(owner)
	}
	return materialHash(append(append(b, 0), raw...))
}
