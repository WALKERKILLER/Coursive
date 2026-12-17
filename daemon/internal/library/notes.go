package library

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path"
	"path/filepath"
	"strings"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/canvas"
	"github.com/walkerkiller/coursive/daemon/internal/store"
)

// SaveNote writes notes/<title>-<id>.md with YAML front matter and indexes it.
func (l *Library) SaveNote(ctx context.Context, n store.Note) (store.Note, error) {
	l.commits.Lock()
	defer l.commits.Unlock()
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return n, err
	}
	defer root.Close()
	if err := l.recoverMirrors(ctx); err != nil {
		return n, err
	}
	return l.saveNoteLocked(ctx, root, n, nil)
}

func (l *Library) saveNoteLocked(ctx context.Context, root *os.Root, n store.Note, creation *creationReceipt) (store.Note, error) {
	if n.ID != "" && !canvas.ValidStudyID(n.ID) {
		return n, ErrStudyInvalid
	}
	var err error
	guarded := n.BaseBody != nil || n.BaseTitle != nil
	var old store.Note
	if n.ID == "" {
		n.ID = NewID()
	} else {
		old, err = l.Store.Note(ctx, n.ID)
		if err != nil && !errors.Is(err, sql.ErrNoRows) {
			return n, err
		}
		if creation != nil && err == nil {
			return n, ErrCreationIncomplete
		}
		if (n.CreateOnly && err == nil) || (guarded && errors.Is(err, sql.ErrNoRows)) {
			return n, ErrStudyConflict
		}
	}
	var original []byte
	if old.Path != "" {
		original, err = indexedNoteBytes(root, old.Path)
		if err != nil {
			return n, err
		}
	}
	if guarded && old.ID != "" {
		current, ok := parseNoteText(string(original))
		if !ok || current.ID != n.ID || (n.CourseID != "" && old.CourseID != n.CourseID) || old.LectureID != n.LectureID {
			return n, ErrStudyConflict
		}
		if n.BaseBody != nil && current.Body != noteBody(*n.BaseBody) || n.BaseTitle != nil && current.Title != *n.BaseTitle {
			return n, ErrStudyConflict
		}
		n.Pinned = old.Pinned
	}
	n.Title = noteTitle(n.Title)
	var dir string
	switch {
	case n.LectureID != "":
		c, _, _, err := l.ensureLectureLocked(ctx, n.LectureID)
		if err != nil {
			return n, err
		}
		dir, n.CourseID = c.Dir+"/materials/notes", c.ID
	case n.CourseID != "":
		c, err := l.Store.Course(ctx, n.CourseID)
		if err != nil {
			return n, err
		}
		if c.Dir == "" {
			c.Dir, err = l.ensureCourseLocked(ctx, n.CourseID)
			if err != nil {
				return n, err
			}
		}
		dir = c.Dir + "/materials/notes"
	default:
		dir = l.Native.Snapshot().Personal().Dir() + "/materials/notes"
	}
	n.Path = dir + "/" + Sanitize(n.Title, "笔记") + "-" + n.ID + ".md"
	if !isNotePath(n.Path) {
		return n, ErrStudyInvalid
	}
	if err := canvas.CheckedLibraryDir(root, dir, true); err != nil {
		return n, err
	}
	if creation != nil {
		if err := checkUnindexedNoteCreation(root, dir, n.ID); err != nil {
			return n, err
		}
	}
	var before []byte
	if old.Path == n.Path {
		before = original
	}
	stamp := time.Now()
	n.CreatedAt, n.UpdatedAt = old.CreatedAt, stamp.Unix()
	if n.CreatedAt == 0 {
		n.CreatedAt = n.UpdatedAt
	}
	fm := fmt.Sprintf("---\nschema: coursive/note@1\nid: %s\ntitle: %q\ncourse_id: %q\nlecture_id: %q\nsource: %s\npinned: %t\ncreated_at: %s\nupdated_at: %s\n---\n\n",
		n.ID, n.Title, n.CourseID, n.LectureID, orDefault(n.Source, "user"), n.Pinned, time.Unix(n.CreatedAt, 0).Format(time.RFC3339), stamp.Format(time.RFC3339))
	n.Body = noteBody(n.Body)
	m := l.beginMirror()
	err = l.Store.PutNoteMirrored(ctx, m.token(), n, func() error {
		if err := m.replaceRooted(root, n.Path, before, []byte(fm+n.Body)); err != nil {
			return err
		}
		if original != nil && old.Path != n.Path {
			return m.replaceRooted(root, old.Path, original, nil)
		}
		if creation != nil {
			return m.writeJSON(creation.path(), creation, true)
		}
		return nil
	})
	m.finish(ctx, err)
	if err != nil {
		return n, err
	}
	var removed string
	if old.LectureID != n.LectureID {
		l.updateLectureNotePaths(ctx, root, old.LectureID, old.Path, "")
	} else if old.Path != n.Path {
		removed = old.Path
	}
	l.updateLectureNotePaths(ctx, root, n.LectureID, removed, n.Path)
	return l.Store.Note(ctx, n.ID)
}

func (l *Library) DeleteNote(ctx context.Context, id string) error {
	l.commits.Lock()
	defer l.commits.Unlock()
	if err := l.recoverMirrors(ctx); err != nil {
		return err
	}
	n, err := l.Store.Note(ctx, id)
	if err != nil {
		return err
	}
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return err
	}
	defer root.Close()
	var before []byte
	if n.Path != "" {
		before, err = indexedNoteBytes(root, n.Path)
		if err != nil {
			return err
		}
	}
	if before == nil {
		err = l.Store.DeleteNote(ctx, id)
	} else {
		m := l.beginMirror()
		err = l.Store.DeleteNoteMirrored(ctx, m.token(), id, func() error {
			return m.replaceRooted(root, n.Path, before, nil)
		})
		m.finish(ctx, err)
	}
	if err != nil {
		return err
	}
	l.updateLectureNotePaths(ctx, root, n.LectureID, n.Path, "")
	return nil
}

// Reindex accepts nested Markdown under notes/ and direct files of course notes directories.
func indexedNoteBytes(root *os.Root, rel string) ([]byte, error) {
	if !isNotePath(rel) {
		return nil, ErrStudyInvalid
	}
	if err := canvas.CheckedLibraryDir(root, path.Dir(rel), false); err != nil {
		if os.IsNotExist(err) {
			return nil, nil
		}
		return nil, err
	}
	return mirrorFileBytes(root, rel)
}

func isNotePath(rel string) bool {
	dir := path.Dir(rel)
	return path.Clean(rel) == rel && !strings.Contains(rel, "\\") && strings.HasSuffix(rel, ".md") &&
		strings.HasPrefix(dir, "spaces/") && strings.Contains(dir, "/materials/notes") && (strings.HasSuffix(dir, "/materials/notes") || strings.Contains(dir, "/materials/notes/"))
}

func noteTitle(title string) string {
	if strings.TrimSpace(title) == "" {
		return "未命名笔记"
	}
	return title
}

// Blank LF lines after the front matter separate it from the indexed body.
func noteBody(text string) string { return strings.TrimLeft(text, "\n") }

func parseNoteText(s string) (store.Note, bool) {
	if !strings.HasPrefix(s, "---\n") {
		return store.Note{}, false
	}
	end := strings.Index(s[4:], "\n---")
	if end < 0 {
		return store.Note{}, false
	}
	n := store.Note{Body: noteBody(s[4+end+4:])}
	for _, ln := range strings.Split(s[4:4+end], "\n") {
		k, v, ok := strings.Cut(ln, ":")
		if !ok {
			continue
		}
		v = strings.TrimSpace(v)
		if uq, err := unquote(v); err == nil {
			v = uq
		}
		switch strings.TrimSpace(k) {
		case "id":
			n.ID = v
		case "title":
			n.Title = v
		case "course_id":
			n.CourseID = v
		case "lecture_id":
			n.LectureID = v
		case "source":
			n.Source = v
		case "pinned":
			n.Pinned = v == "true"
		case "created_at":
			n.CreatedAt = isoUnix(v)
		case "updated_at":
			n.UpdatedAt = isoUnix(v)
		}
	}
	return n, n.ID != ""
}

func unquote(s string) (string, error) {
	if len(s) >= 2 && s[0] == '"' {
		var out string
		err := json.Unmarshal([]byte(s), &out)
		return out, err
	}
	return s, errors.New("not quoted")
}

// reindexNotes refreshes registered files first. A live path, even if
// temporarily unreadable, keeps its identity while other copies arrive.
func (l *Library) reindexNotes(ctx context.Context) (int, error) {
	prior, err := l.Store.Notes(ctx, "", "")
	if err != nil {
		return 0, err
	}
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return 0, err
	}
	defer root.Close()

	byID := make(map[string]store.Note, len(prior))
	boundPaths := make(map[string]bool, len(prior))
	missing := map[string]bool{}
	indexed := map[string]bool{}
	put := func(n store.Note, rel string) error {
		n.Path = rel
		if prior, ok := byID[n.ID]; ok {
			n.Pinned = prior.Pinned
		}
		if err := l.Store.PutNote(ctx, n); err != nil {
			return err
		}
		indexed[n.ID] = true
		return nil
	}

	for _, old := range prior {
		byID[old.ID] = old
		if !isNotePath(old.Path) {
			// Keep the row (and pin) until a native note with the same ID
			// proves its new binding. Never open an out-of-scope path.
			old.Path = ""
			byID[old.ID] = old
			continue
		}
		if err := ctx.Err(); err != nil {
			return len(indexed), err
		}
		body, err := indexedNoteBytes(root, old.Path)
		if err == nil && body == nil {
			missing[old.ID] = true
			continue
		}
		boundPaths[old.Path] = true
		if err == nil {
			if n, ok := parseNoteText(string(body)); ok && n.ID == old.ID {
				if err := put(n, old.Path); err != nil {
					return len(indexed), err
				}
			}
		}
	}

	// Keep the established walk precedence for IDs with no remaining binding.
	// Existing files use their registered paths, even if a duplicate sorts later.
	for _, space := range l.Native.Snapshot().Spaces {
		dir := space.Dir() + "/materials/notes"
		base := l.Abs(dir)
		err := filepath.WalkDir(base, func(name string, entry os.DirEntry, err error) error {
			if name == base && errors.Is(err, os.ErrNotExist) {
				return nil
			}
			if err != nil {
				return err
			}
			if err := ctx.Err(); err != nil {
				return err
			}
			if !entry.Type().IsRegular() {
				return nil
			}
			rel := l.Rel(name)
			if !isNotePath(rel) || boundPaths[rel] {
				return nil
			}
			raw, err := indexedNoteBytes(root, rel)
			if err != nil {
				return err
			}
			n, ok := parseNoteText(string(raw))
			if !ok || (byID[n.ID].Path != "" && !missing[n.ID]) {
				return nil
			}
			return put(n, rel)
		})
		if err != nil {
			return len(indexed), err
		}
	}
	for id := range missing {
		if !indexed[id] {
			if err := l.Store.DeleteNote(ctx, id); err != nil {
				return len(indexed), err
			}
		}
	}
	return len(indexed), nil
}
