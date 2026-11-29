package library

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"os"
	"path"
	"path/filepath"
	"runtime"
	"strings"

	"github.com/walkerkiller/coursive/daemon/internal/filecommit"
)

// Mirrored writes change the index and a JSON file in the library together
// (activity.json, quizzes/<id>.json). The file changes inside the index
// transaction, so a file that cannot be written keeps the change out of the
// index. Two windows remain, and are closed like this:
//   - Readers of the files: writers and Reindex hold l.mirrorMu, so Reindex
//     never imports a file whose transaction has not settled.
//   - A crash between the file change and the commit: before changing a
//     file, the write journals its previous bytes in .mirror-journal/, and
//     the transaction records the journal's token (store.MirrorCommitted).
//     recoverMirrors, run when the library opens and before Reindex, keeps
//     the files of committed tokens and restores the others.
//
// A journal whose token is missing because library.db itself was deleted is
// treated as uncommitted: the previous file returns.

const journalDir = ".mirror-journal"

type journalEntry struct {
	Path      string  `json:"path"` // library-relative, slash separated
	Existed   bool    `json:"existed"`
	Old       []byte  `json:"old,omitempty"`
	MoveTo    string  `json:"move_to,omitempty"`
	Rooted    bool    `json:"rooted,omitempty"`
	AfterHash *string `json:"after_hash,omitempty"` // nil for older journals, empty for a removed file
}

type journal struct {
	Token   string         `json:"token"`
	BatchID string         `json:"batch_id,omitempty"`
	Entries []journalEntry `json:"entries"`
}

// mirrorTx journals the file changes of one index transaction.
type mirrorTx struct {
	l *Library
	j journal
}

func (l *Library) beginMirror() *mirrorTx { return &mirrorTx{l: l, j: journal{Token: NewID()}} }

func (m *mirrorTx) token() string { return m.j.Token }

func (l *Library) journalPath(token string) string {
	return filepath.Join(l.Root, journalDir, token+".json")
}

// replace journals a file's previous bytes before replacing it with JSON.
func (m *mirrorTx) replace(path string, v any) error {
	b, err := json.MarshalIndent(v, "", "  ")
	if err != nil {
		return err
	}
	return m.change(path, append(b, '\n'), false)
}

func (m *mirrorTx) remove(path string) error { return m.change(path, nil, true) }

func (m *mirrorTx) record(e journalEntry) error {
	m.j.Entries = append(m.j.Entries, e)
	if err := m.save(); err != nil {
		m.j.Entries = m.j.Entries[:len(m.j.Entries)-1]
		return err
	}
	return nil
}

func (m *mirrorTx) move(root *os.Root, from, to string) error {
	info, err := root.Lstat(from)
	if err != nil {
		return err
	}
	if !info.Mode().IsRegular() && !info.IsDir() {
		return ErrStudyInvalid
	}
	if err := vacantCoursePath(root, to); err != nil {
		return err
	}
	if err := m.record(journalEntry{Path: from, MoveTo: to}); err != nil {
		return err
	}
	if info.Mode().IsRegular() {
		// Link reserves the new name without replacing another file, including
		// a file created between the occupancy check and the move.
		if err := root.Link(from, to); err != nil {
			return err
		}
		return root.Remove(from)
	}
	return root.Rename(from, to)
}

func (m *mirrorTx) replaceRooted(root *os.Root, rel string, before, after []byte) error {
	current, err := mirrorFileBytes(root, rel)
	if err != nil {
		return err
	}
	if (current == nil) != (before == nil) || !bytes.Equal(current, before) {
		return fmt.Errorf("%w: file changed at %q", ErrStudyConflict, rel)
	}
	hash := ""
	if after != nil {
		hash = materialHash(after)
	}
	if err := m.record(journalEntry{Path: rel, Existed: before != nil, Old: before, Rooted: true, AfterHash: &hash}); err != nil {
		return err
	}
	if after == nil {
		return root.Remove(rel)
	}
	return filecommit.PrivateBytes(root, rel, after)
}

// A missing file has a nil image. An existing empty file has a non-nil image.
func mirrorFileBytes(root *os.Root, rel string) ([]byte, error) {
	info, err := root.Lstat(rel)
	if errors.Is(err, os.ErrNotExist) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	if !info.Mode().IsRegular() {
		return nil, fmt.Errorf("%w: expected a regular file at %q", ErrStudyConflict, rel)
	}
	return root.ReadFile(rel)
}

func (m *mirrorTx) change(path string, b []byte, remove bool) error {
	old, err := os.ReadFile(path)
	if err != nil && !errors.Is(err, os.ErrNotExist) {
		return err
	}
	if err := m.record(journalEntry{Path: m.l.Rel(path), Existed: err == nil, Old: old}); err != nil {
		return err
	}
	if remove {
		if err := os.Remove(path); err != nil && !errors.Is(err, os.ErrNotExist) {
			return err
		}
	} else if err := filecommit.WriteFile(path, b, 0644); err != nil {
		return err
	}
	return nil
}

func (m *mirrorTx) save() error {
	dir := filepath.Join(m.l.Root, journalDir)
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return err
	}
	b, err := json.Marshal(m.j)
	if err != nil {
		return err
	}
	if err := filecommit.WriteFile(m.l.journalPath(m.j.Token), b, 0644); err != nil {
		return err
	}
	return syncDir(dir)
}

// finish settles the files once the index transaction returned err.
func (m *mirrorTx) finish(ctx context.Context, err error) {
	// SQLite may report cancellation after files were published.
	ctx = context.WithoutCancel(ctx)
	if len(m.j.Entries) == 0 {
		return
	}
	committed := err == nil
	if !committed {
		ok, qerr := m.l.Store.MirrorCommitted(ctx, m.j.Token)
		if qerr != nil {
			log.Printf("mirror %s: outcome unknown, left for recovery: %v", m.j.Token, qerr)
			return
		}
		committed = ok
	}
	if err := m.l.settleMirror(ctx, m.j, committed); err != nil {
		log.Printf("mirror %s: %v", m.token(), err)
	}
}

// settleMirror is shared by normal completion and startup recovery. A token
// recorded in SQLite proves that the published files belong to a commit.
func (l *Library) settleMirror(ctx context.Context, j journal, committed bool) error {
	if !committed {
		var conflict, failure error
		for i := len(j.Entries) - 1; i >= 0; i-- {
			entry := j.Entries[i]
			if err := l.restoreEntry(entry); err != nil {
				if errors.Is(err, ErrStudyConflict) {
					conflict = err
					continue
				}
				failure = errors.Join(failure, fmt.Errorf("restore %s: %w", entry.Path, err))
			}
		}
		if failure != nil {
			return failure
		}
		if conflict != nil {
			owner := j.BatchID
			if !courseBatchID.MatchString(owner) {
				owner = j.Token
			}
			dir := l.Abs(journalDir)
			if err := os.Rename(l.journalPath(j.Token), filepath.Join(dir, owner+".conflict")); err != nil {
				return err
			}
			log.Printf("mirror journal %s: retained conflicting files: %v", j.Token, conflict)
			return syncDir(dir)
		}
	}
	return l.dropJournal(ctx, j.Token)
}

func (l *Library) restoreEntry(e journalEntry) error {
	if e.MoveTo != "" || e.Rooted {
		root, err := os.OpenRoot(l.Root)
		if err != nil {
			return err
		}
		defer root.Close()
		if e.MoveTo != "" {
			if err := checkedStudyDir(root, path.Dir(e.Path), false); err != nil {
				return err
			}
			if err := checkedStudyDir(root, path.Dir(e.MoveTo), false); err != nil {
				return err
			}
			beforeInfo, before := root.Lstat(e.Path)
			afterInfo, after := root.Lstat(e.MoveTo)
			if before == nil && os.IsNotExist(after) {
				return nil
			}
			if os.IsNotExist(before) && after == nil {
				return root.Rename(e.MoveTo, e.Path)
			}
			if before == nil && after == nil && os.SameFile(beforeInfo, afterInfo) {
				return root.Remove(e.MoveTo)
			}
			if before != nil && !os.IsNotExist(before) {
				return before
			}
			if after != nil && !os.IsNotExist(after) {
				return after
			}
			return fmt.Errorf("%w: ambiguous move %q to %q", ErrStudyConflict, e.Path, e.MoveTo)
		}
		if e.AfterHash != nil {
			current, err := mirrorFileBytes(root, e.Path)
			if err != nil {
				return err
			}
			if (current != nil) == e.Existed && bytes.Equal(current, e.Old) {
				return nil // change never published, or already restored
			}
			hash := ""
			if current != nil {
				hash = materialHash(current)
			}
			if hash != *e.AfterHash {
				return fmt.Errorf("%w: independently changed file %q", ErrStudyConflict, e.Path)
			}
		}
		if e.Existed {
			return filecommit.PrivateBytes(root, e.Path, e.Old)
		}
		if err := root.Remove(e.Path); !os.IsNotExist(err) {
			return err
		}
		return nil
	}
	p := l.Abs(e.Path)
	if !e.Existed {
		if err := os.Remove(p); err != nil && !errors.Is(err, os.ErrNotExist) {
			return err
		}
		return nil
	}
	return filecommit.WriteFile(p, e.Old, 0644)
}

func (l *Library) dropJournal(ctx context.Context, token string) error {
	path := l.journalPath(token)
	if err := os.Remove(path); err != nil && !errors.Is(err, os.ErrNotExist) {
		return err
	}
	if err := syncDir(filepath.Dir(path)); err != nil && !errors.Is(err, os.ErrNotExist) {
		return err
	}
	return l.Store.ForgetMirrorCommit(ctx, token)
}

// Called after startup recovery, under the same lock as journal publication.
func (l *Library) pruneOrphanMirrorCommits(ctx context.Context) error {
	entries, err := os.ReadDir(l.Abs(journalDir))
	if err != nil && !errors.Is(err, os.ErrNotExist) {
		return err
	}
	if len(entries) != 0 {
		return nil
	}
	return l.Store.PruneOrphanMirrorCommits(ctx)
}

// recoverMirrors settles journals left by an interrupted write. The caller
// holds l.mirrorMu.
func (l *Library) recoverMirrors(ctx context.Context) error {
	dir := filepath.Join(l.Root, journalDir)
	ents, err := os.ReadDir(dir)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	} else if err != nil {
		return err
	}
	for _, d := range ents {
		p := filepath.Join(dir, d.Name())
		if strings.HasSuffix(d.Name(), ".conflict") {
			continue
		}
		if !strings.HasSuffix(d.Name(), ".json") {
			os.Remove(p) // an interrupted journal write; its file change never started
			continue
		}
		var j journal
		b, err := os.ReadFile(p)
		if err == nil {
			err = json.Unmarshal(b, &j)
		}
		if err != nil || j.Token+".json" != d.Name() {
			return fmt.Errorf("mirror journal %s: unreadable", d.Name())
		}
		ok, err := l.Store.MirrorCommitted(ctx, j.Token)
		if err != nil {
			return err
		}
		if err := l.settleMirror(ctx, j, ok); err != nil {
			return fmt.Errorf("mirror journal %s: %w", j.Token, err)
		}
	}
	return nil
}

func syncDir(dir string) error {
	f, err := os.Open(dir)
	if err != nil {
		return err
	}
	defer f.Close()
	if runtime.GOOS == "windows" {
		// FlushFileBuffers rejects directory handles. The journal and
		// mirrored files themselves are flushed before replacement.
		return nil
	}
	return f.Sync()
}
