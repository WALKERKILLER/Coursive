package library

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"log"
	"os"
	"path"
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
	AfterHash *string `json:"after_hash,omitempty"` // intended bytes, empty for removal, nil for unverified entries
}

type journal struct {
	Token           string         `json:"token"`
	BatchID         string         `json:"batch_id,omitempty"`
	CoursewareStage string         `json:"courseware_stage,omitempty"`
	Entries         []journalEntry `json:"entries"`
}

// mirrorTx journals the file changes of one index transaction.
type mirrorTx struct {
	l *Library
	j journal
}

func (l *Library) beginMirror() *mirrorTx { return &mirrorTx{l: l, j: journal{Token: NewID()}} }

func (m *mirrorTx) token() string { return m.j.Token }

func (l *Library) openMirrorJournal(create bool) (*os.Root, error) {
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return nil, err
	}
	defer root.Close()
	return openMirrorJournalDirectory(root, create)
}

// A missing directory is an empty journal when create is false.
func openMirrorJournalDirectory(root *os.Root, create bool) (*os.Root, error) {
	before, err := root.Lstat(journalDir)
	if errors.Is(err, os.ErrNotExist) {
		if !create {
			return nil, nil
		}
		if err := root.Mkdir(journalDir, 0o700); err != nil && !errors.Is(err, os.ErrExist) {
			return nil, err
		}
		before, err = root.Lstat(journalDir)
	}
	if err != nil {
		return nil, err
	}
	if !before.IsDir() || before.Mode()&os.ModeSymlink != 0 {
		return nil, fmt.Errorf("%w: invalid mirror journal directory", ErrStudyInvalid)
	}
	dir, err := root.OpenRoot(journalDir)
	if errors.Is(err, os.ErrNotExist) {
		return nil, fileChanged(journalDir)
	}
	if err != nil {
		return nil, err
	}
	actual, err := dir.Stat(".")
	if err != nil || !os.SameFile(before, actual) {
		dir.Close()
		return nil, fileChanged(journalDir)
	}
	return dir, nil
}

func checkJournalLeaf(dir *os.Root, name string) error {
	info, err := dir.Lstat(name)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err == nil && !info.Mode().IsRegular() {
		return fmt.Errorf("%w: invalid mirror journal file %q", ErrStudyInvalid, name)
	}
	return err
}

// publishJSON uses the same guarded publication as other journal files.
func (m *mirrorTx) publishJSON(rel string, value any) error {
	root, err := os.OpenRoot(m.l.Root)
	if err != nil {
		return err
	}
	defer root.Close()
	if dir := path.Dir(rel); dir != "." {
		if err := checkedLibraryDir(root, dir, value != nil); err != nil &&
			!(value == nil && errors.Is(err, os.ErrNotExist)) {
			return err
		}
	}
	before, err := mirrorFileBytes(root, rel)
	if err != nil {
		return err
	}
	if value == nil {
		return m.replaceRooted(root, rel, before, nil)
	}
	raw, err := json.MarshalIndent(value, "", "  ")
	if err != nil {
		return err
	}
	return m.replaceRooted(root, rel, before, append(raw, '\n'))
}

func (m *mirrorTx) record(e journalEntry) error {
	m.j.Entries = append(m.j.Entries, e)
	if err := m.save(); err != nil {
		m.j.Entries = m.j.Entries[:len(m.j.Entries)-1]
		return err
	}
	return nil
}

func (m *mirrorTx) move(root *os.Root, from, to string) error {
	return m.moveWithRollbackHash(root, from, to, nil)
}

// A rollback hash keeps recovery from taking an independently changed file.
func (m *mirrorTx) moveWithRollbackHash(root *os.Root, from, to string, hash *string) error {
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
	if err := m.record(journalEntry{Path: from, MoveTo: to, AfterHash: hash}); err != nil {
		return err
	}
	if info.Mode().IsRegular() || path.Dir(to) == m.j.CoursewareStage || from == m.j.CoursewareStage+"/output" {
		return moveVacantCourseFile(root, from, to)
	}
	return root.Rename(from, to)
}

func moveVacantCourseFile(root *os.Root, from, to string) error {
	err := filecommit.MoveNew(root, from, to)
	if errors.Is(err, os.ErrExist) {
		return fileChanged(to)
	}
	return err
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
		if before == nil {
			return nil // the delete was already reflected on disk
		}
		return root.Remove(rel)
	}
	return filecommit.PrivateBytes(root, rel, after)
}

// A missing file has a nil image. An existing empty file has a non-nil image.
func mirrorFileBytes(root *os.Root, rel string) ([]byte, error) {
	f, err := openRootedRegularFile(root, rel)
	switch {
	case errors.Is(err, os.ErrNotExist):
		return nil, nil
	case errors.Is(err, ErrStudyInvalid):
		return nil, fmt.Errorf("%w: expected a regular file at %q", ErrStudyConflict, rel)
	case err != nil:
		return nil, err
	}
	defer f.Close()
	return io.ReadAll(f)
}

func (m *mirrorTx) save() error {
	dir, err := m.l.openMirrorJournal(true)
	if err != nil {
		return err
	}
	defer dir.Close()
	name := m.j.Token + ".json"
	if err := checkJournalLeaf(dir, name); err != nil {
		return err
	}
	b, err := json.Marshal(m.j)
	if err != nil {
		return err
	}
	if err := filecommit.Replace(dir, name, bytes.NewReader(b), 0644); err != nil {
		return err
	}
	return syncDirectory(dir.Open("."))
}

// finish settles the files once the index transaction returned err.
func (m *mirrorTx) finish(ctx context.Context, err error) {
	// SQLite may report cancellation after files were published.
	ctx = context.WithoutCancel(ctx)
	if len(m.j.Entries) == 0 && m.j.CoursewareStage == "" {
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
	dir, err := l.openMirrorJournal(false)
	if err != nil {
		return err
	}
	if dir != nil {
		defer dir.Close()
	}
	return l.settleMirrorInDir(ctx, dir, j, committed)
}

func (l *Library) settleMirrorInDir(ctx context.Context, dir *os.Root, j journal, committed bool) error {
	if j.CoursewareStage != "" {
		if _, err := coursewareStageFor(j); err != nil {
			return err
		}
	}
	if !committed {
		var conflict, failure error
		for i := len(j.Entries) - 1; i >= 0; i-- {
			entry := j.Entries[i]
			if err := l.restoreEntry(ctx, entry, j.CoursewareStage); err != nil {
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
			if dir == nil {
				return os.ErrNotExist
			}
			from, to := j.Token+".json", owner+".conflict"
			if err := checkJournalLeaf(dir, from); err != nil {
				return err
			}
			if err := checkJournalLeaf(dir, to); err != nil {
				return err
			}
			if err := dir.Rename(from, to); err != nil {
				return err
			}
			log.Printf("mirror journal %s: retained conflicting files: %v", j.Token, conflict)
			return syncDirectory(dir.Open("."))
		}
	}
	if j.CoursewareStage != "" {
		if err := l.discardCoursewareStage(j.CoursewareStage); err != nil {
			return err
		}
	}
	return l.dropJournalInDir(ctx, dir, j.Token)
}

func (l *Library) restoreEntry(ctx context.Context, e journalEntry, stage string) error {
	if e.MoveTo != "" || e.Rooted {
		root, err := os.OpenRoot(l.Root)
		if err != nil {
			return err
		}
		defer root.Close()
		if e.MoveTo != "" {
			disposable := stage != "" && (e.Path == stage+"/output" || strings.HasPrefix(e.Path, stage+"/output/"))
			stagedRemoval := stage != "" && path.Dir(e.MoveTo) == stage
			if err := checkedStudyDir(root, path.Dir(e.Path), false); err != nil &&
				!(disposable && errors.Is(err, os.ErrNotExist)) {
				return err
			}
			if err := checkedStudyDir(root, path.Dir(e.MoveTo), false); err != nil &&
				!((disposable || stagedRemoval) && errors.Is(err, os.ErrNotExist)) {
				return err
			}
			beforeInfo, before := root.Lstat(e.Path)
			afterInfo, after := root.Lstat(e.MoveTo)
			if disposable && os.IsNotExist(before) && os.IsNotExist(after) {
				return nil // Stage cleanup finished before the journal could be removed.
			}
			if before == nil && os.IsNotExist(after) {
				return nil
			}
			if after == nil && (os.IsNotExist(before) || (before == nil && os.SameFile(beforeInfo, afterInfo))) {
				if e.AfterHash != nil {
					if !afterInfo.Mode().IsRegular() {
						return fileChanged(e.MoveTo)
					}
					hash, _, err := courseFileVersion(ctx, root, e.MoveTo)
					if err != nil {
						return err
					}
					if hash != *e.AfterHash {
						return fileChanged(e.MoveTo)
					}
				}
				if before == nil {
					return root.Remove(e.MoveTo)
				}
				if afterInfo.Mode().IsRegular() || stagedRemoval || disposable {
					return moveVacantCourseFile(root, e.MoveTo, e.Path)
				}
				return root.Rename(e.MoveTo, e.Path)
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
	dir, err := l.openMirrorJournal(false)
	if err != nil {
		return err
	}
	if dir != nil {
		defer dir.Close()
	}
	return l.dropJournalInDir(ctx, dir, token)
}

func (l *Library) dropJournalInDir(ctx context.Context, dir *os.Root, token string) error {
	if dir != nil {
		name := token + ".json"
		if err := checkJournalLeaf(dir, name); err != nil {
			return err
		}
		if err := dir.Remove(name); err != nil && !errors.Is(err, os.ErrNotExist) {
			return err
		}
		if err := syncDirectory(dir.Open(".")); err != nil {
			return err
		}
	}
	return l.Store.ForgetMirrorCommit(ctx, token)
}

// Called after startup recovery, under the same lock as journal publication.
func (l *Library) pruneOrphanMirrorCommits(ctx context.Context) error {
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return err
	}
	defer root.Close()
	for _, kind := range coursewareStageKinds {
		lease, err := acquireArtifactLease(root, kind, "")
		if err != nil || lease == nil {
			return err
		}
		defer lease.Close()
	}
	dir, err := openMirrorJournalDirectory(root, false)
	if err != nil {
		return err
	}
	if dir == nil {
		return l.Store.PruneOrphanMirrorCommits(ctx)
	}
	defer dir.Close()
	entries, err := fs.ReadDir(dir.FS(), ".")
	if err != nil {
		return err
	}
	for _, d := range entries {
		if strings.HasSuffix(d.Name(), ".json") || strings.HasSuffix(d.Name(), ".conflict") {
			return nil
		}
	}
	return l.Store.PruneOrphanMirrorCommits(ctx)
}

// recoverMirrors settles journals left by an interrupted write. The caller
// holds l.mirrorMu.
func (l *Library) recoverMirrors(ctx context.Context) error {
	dir, err := l.openMirrorJournal(false)
	if err != nil || dir == nil {
		return err
	}
	defer dir.Close()
	ents, err := fs.ReadDir(dir.FS(), ".")
	if err != nil {
		return err
	}
	for _, d := range ents {
		token, ok := strings.CutSuffix(d.Name(), ".json")
		if !ok {
			// A publication can still be writing its temporary file.
			continue
		}
		j, err := readMirrorJournal(dir, token)
		if errors.Is(err, os.ErrNotExist) {
			continue
		}
		if err != nil {
			return err
		}
		if j.CoursewareStage != "" {
			err = l.recoverCoursewareMirror(ctx, dir, j)
		} else {
			err = l.recoverMirror(ctx, dir, j)
		}
		if err != nil {
			return fmt.Errorf("mirror journal %s: %w", d.Name(), err)
		}
	}
	return nil
}

func readMirrorJournal(dir *os.Root, token string) (journal, error) {
	var j journal
	file, err := openRootedRegularFile(dir, token+".json")
	if err != nil {
		return j, err
	}
	defer file.Close()
	b, err := io.ReadAll(file)
	if err != nil {
		return j, err
	}
	wire := struct {
		*journal
		ParseStage string `json:"parse_stage"`
	}{journal: &j}
	if err := json.Unmarshal(b, &wire); err != nil || j.Token != token {
		return j, fmt.Errorf("mirror journal %s: unreadable", token)
	}
	if j.CoursewareStage == "" {
		j.CoursewareStage = wire.ParseStage
	} else if wire.ParseStage != "" && wire.ParseStage != j.CoursewareStage {
		return j, fmt.Errorf("mirror journal %s: conflicting stage", token)
	}
	return j, nil
}

func (l *Library) recoverMirror(ctx context.Context, dir *os.Root, j journal) error {
	ok, err := l.Store.MirrorCommitted(ctx, j.Token)
	if err != nil {
		return err
	}
	return l.settleMirrorInDir(ctx, dir, j, ok)
}

func syncDir(dir string) error { return syncDirectory(os.Open(dir)) }

func syncDirectory(f *os.File, err error) error {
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
