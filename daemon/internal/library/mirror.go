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
	"slices"
	"strings"

	"github.com/walkerkiller/coursive/daemon/internal/canvas"
	"github.com/walkerkiller/coursive/daemon/internal/canvasfiles"
	"github.com/walkerkiller/coursive/daemon/internal/vault"
	"github.com/walkerkiller/coursive/daemon/internal/vault/filecommit"
)

// A prepared journal has rollback images. Once the verified postimages
// are committed on disk, losing the SQLite index cannot undo the write.
// The SQL token resolves ambiguous outcomes before the disk transition.
const journalDir = ".mirror-journal"
const journalPublicationLease = ".publish.lock"

type journalEntry = vault.Entry
type journal = vault.Journal

// mirrorTx journals the file changes of one index transaction.
type mirrorTx struct {
	catalogCommit func(bool)
	l             *Library
	j             journal
}

func (l *Library) beginMirror() *mirrorTx {
	return &mirrorTx{l: l, j: journal{Token: NewID(), Phase: vault.Prepared}}
}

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
	dir, err := openRootedDirectory(root, journalDir)
	if errors.Is(err, os.ErrNotExist) {
		if !create {
			return nil, nil
		}
		if err := vault.At(root).Mkdir(journalDir, 0o700); err != nil && !errors.Is(err, os.ErrExist) {
			return nil, err
		}
		dir, err = openRootedDirectory(root, journalDir)
		if errors.Is(err, os.ErrNotExist) {
			return nil, canvas.FileChanged(journalDir)
		}
	}
	if errors.Is(err, ErrStudyInvalid) {
		return nil, fmt.Errorf("%w: invalid mirror journal directory", ErrStudyInvalid)
	}
	return dir, err
}

func checkJournalLeaf(dir *os.Root, name string) error {
	info, err := dir.Lstat(name)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err == nil && !info.Mode().IsRegular() {
		return fmt.Errorf("%w: expected a regular file at %q", ErrStudyInvalid, name)
	}
	return err
}

// publishJSON uses the same guarded publication as other journal files.
func (m *mirrorTx) publishJSON(rel string, value any) error {
	return m.writeJSON(rel, value, false)
}

func (m *mirrorTx) writeJSON(rel string, value any, vacant bool) error {
	root, err := os.OpenRoot(m.l.Root)
	if err != nil {
		return err
	}
	defer root.Close()
	if dir := path.Dir(rel); dir != "." {
		if err := canvas.CheckedLibraryDir(root, dir, value != nil); err != nil &&
			!(value == nil && errors.Is(err, os.ErrNotExist)) {
			return err
		}
	}
	var before []byte
	if !vacant {
		before, err = mirrorFileBytes(root, rel)
		if err != nil {
			return err
		}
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
	return vault.At(root).Rename(from, to)
}

func moveVacantCourseFile(root *os.Root, from, to string) error {
	err := filecommit.MoveNew(root, from, to)
	if errors.Is(err, os.ErrExist) {
		return canvas.FileChanged(to)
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
		if err := vault.At(root).Remove(rel); err != nil {
			return err
		}
		dir, err := vault.Directory(root, path.Dir(rel), false)
		if err != nil {
			return err
		}
		defer dir.Close()
		return vault.Sync(dir)
	}
	return vault.Publish(root, rel, after)
}

// A missing file has a nil image. An existing empty file has a non-nil image.
func mirrorFileBytes(root *os.Root, rel string) ([]byte, error) {
	f, err := canvas.OpenRootedRegularFile(root, rel)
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
	return writeMirrorJournal(dir, m.j.Token+".json", m.j)
}

func writeMirrorJournal(dir *os.Root, name string, j journal) error {
	lease, err := acquireLibraryLease(dir, journalPublicationLease)
	if err != nil {
		return err
	}
	if lease == nil {
		return canvas.FileChanged(journalDir)
	}
	defer lease.Close()
	if err := checkJournalLeaf(dir, name); err != nil {
		return err
	}
	b, err := json.Marshal(j)
	if err != nil {
		return err
	}
	return vault.Publish(dir, name, b)
}

// finish settles the files once the index transaction returned err.
func (m *mirrorTx) finish(ctx context.Context, err error) {
	// SQLite may report cancellation after files were published.
	ctx = context.WithoutCancel(ctx)
	committed := err == nil
	if m.catalogCommit != nil {
		defer func() { m.catalogCommit(committed) }()
	}
	if len(m.j.Entries) == 0 && m.j.CoursewareStage == "" {
		return
	}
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
	persist := func(updated journal) error {
		if dir == nil {
			return os.ErrNotExist
		}
		return writeMirrorJournal(dir, updated.Token+".json", updated)
	}
	if committed && j.Phase == vault.Prepared && len(j.Entries) > 0 {
		root, e := os.OpenRoot(l.Root)
		if e != nil {
			return e
		}
		defer root.Close()
		if e = j.Advance(root, vault.FilesCommitted, persist); e != nil {
			return e
		}
	}
	if committed && j.Phase == vault.FilesCommitted {
		if err := j.Advance(nil, vault.Indexed, persist); err != nil {
			return err
		}
	}
	if !committed {
		pending, err := l.restoreJournalEntries(ctx, j, false)
		if err != nil {
			return err
		}
		if len(pending) > 0 {
			if dir == nil {
				return os.ErrNotExist
			}
			j.Entries = pending
			from := j.Token + ".json"
			if err := writeMirrorJournal(dir, from, j); err != nil {
				return err
			}
			if err := filecommit.MoveNew(dir, from, mirrorConflictName(j)); err != nil {
				return err
			}
			log.Printf("mirror journal %s: retained conflicting files", j.Token)
			return syncDirectory(dir.Open("."))
		}
	}
	if j.CoursewareStage != "" {
		if err := l.discardCoursewareStage(j.CoursewareStage); err != nil {
			return err
		}
	}
	if committed && j.Phase == vault.Indexed {
		if err := j.Advance(nil, vault.Cleaned, persist); err != nil {
			return err
		}
	}
	return l.dropJournalInDir(ctx, dir, j.Token)
}

func mirrorConflictName(j journal) string {
	if courseBatchID.MatchString(j.BatchID) {
		return j.BatchID + "." + j.Token + ".conflict"
	}
	return j.Token + ".conflict"
}

func (l *Library) restoreJournalEntries(ctx context.Context, j journal, repair bool) ([]journalEntry, error) {
	var pending []journalEntry
	var failure error
	for i := len(j.Entries) - 1; i >= 0; i-- {
		entry := j.Entries[i]
		if err := l.restoreEntry(ctx, entry, j.CoursewareStage, repair); err != nil {
			if errors.Is(err, ErrStudyConflict) {
				pending = append(pending, entry)
			} else {
				failure = errors.Join(failure, fmt.Errorf("restore %s: %w", entry.Path, err))
			}
		}
	}
	slices.Reverse(pending)
	return pending, failure
}

func (l *Library) restoreEntry(ctx context.Context, e journalEntry, stage string, repair bool) error {
	if !journalPathValid(e.Path) || (e.MoveTo != "" && !journalPathValid(e.MoveTo)) {
		return ErrStudyInvalid
	}
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return err
	}
	defer root.Close()
	if e.MoveTo != "" {
		return restoreMirrorMove(ctx, root, e, stage, repair)
	}
	if dir := path.Dir(e.Path); dir != "." {
		if err := canvas.CheckedLibraryDir(root, dir, false); err != nil {
			if !e.Existed && errors.Is(err, os.ErrNotExist) {
				return nil
			}
			return err
		}
	}
	if e.AfterHash != nil {
		current, err := mirrorFileBytes(root, e.Path)
		if err != nil {
			return err
		}
		if (current != nil) == e.Existed && bytes.Equal(current, e.Old) {
			return nil // change never published, or already restored
		}
		if repair {
			// A retained conflict may have been edited since rollback stopped.
			// Manual repair only publishes to a vacant path.
			if current != nil || !e.Existed {
				return canvas.FileChanged(e.Path)
			}
			err := filecommit.Create(root, e.Path, bytes.NewReader(e.Old), 0600)
			if errors.Is(err, os.ErrExist) {
				return canvas.FileChanged(e.Path)
			}
			return err
		}
		hash := ""
		if current != nil {
			hash = materialHash(current)
		}
		if hash != *e.AfterHash {
			return fmt.Errorf("%w: independently changed file %q", ErrStudyConflict, e.Path)
		}
	} else if err := checkJournalLeaf(root, e.Path); err != nil {
		return err
	}
	if e.Existed {
		if !e.Rooted {
			return filecommit.Replace(root, e.Path, bytes.NewReader(e.Old), 0644)
		}
		return filecommit.PrivateBytes(root, e.Path, e.Old)
	}
	if err := vault.At(root).Remove(e.Path); !errors.Is(err, os.ErrNotExist) {
		return err
	}
	return nil
}

func journalPathValid(rel string) bool {
	return fs.ValidPath(rel) && canvasfiles.PortablePath(rel)
}

func restoreMirrorMove(ctx context.Context, root *os.Root, e journalEntry, stage string, repair bool) error {
	disposable := stage != "" && (e.Path == stage+"/output" || strings.HasPrefix(e.Path, stage+"/output/"))
	stagedRemoval := stage != "" && path.Dir(e.MoveTo) == stage
	if err := canvas.CheckedLibraryDir(root, path.Dir(e.Path), false); err != nil &&
		!(disposable && errors.Is(err, os.ErrNotExist)) {
		return err
	}
	if err := canvas.CheckedLibraryDir(root, path.Dir(e.MoveTo), false); err != nil &&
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
		if !afterInfo.Mode().IsRegular() && !afterInfo.IsDir() {
			return canvas.FileChanged(e.MoveTo)
		}
		if e.AfterHash != nil {
			if !afterInfo.Mode().IsRegular() {
				return canvas.FileChanged(e.MoveTo)
			}
			hash, _, err := courseFileVersion(ctx, root, e.MoveTo)
			if err != nil {
				return err
			}
			if hash != *e.AfterHash {
				return canvas.FileChanged(e.MoveTo)
			}
		}
		if before == nil {
			return vault.At(root).Remove(e.MoveTo)
		}
		if repair || afterInfo.Mode().IsRegular() || stagedRemoval || disposable {
			return moveVacantCourseFile(root, e.MoveTo, e.Path)
		}
		return vault.At(root).Rename(e.MoveTo, e.Path)
	}
	if before != nil && !os.IsNotExist(before) {
		return before
	}
	if after != nil && !os.IsNotExist(after) {
		return after
	}
	return fmt.Errorf("%w: ambiguous move %q to %q", ErrStudyConflict, e.Path, e.MoveTo)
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
		if err := vault.At(dir).Remove(name); err != nil && !errors.Is(err, os.ErrNotExist) {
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
// holds l.commits.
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
	if err := pruneJournalPublications(dir, ents); err != nil {
		log.Printf("prune mirror journal publications: %v", err)
	}
	for _, d := range ents {
		token, ok := strings.CutSuffix(d.Name(), ".json")
		if !ok {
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

func pruneJournalPublications(dir *os.Root, entries []fs.DirEntry) error {
	var abandoned []string
	for _, d := range entries {
		if d.Type().IsRegular() && filecommit.IsPublicationTemp(d.Name()) {
			abandoned = append(abandoned, d.Name())
		}
	}
	if len(abandoned) == 0 {
		return nil
	}
	// commits coordinates this Library instance. The lease also excludes
	// an active journal publication by a second process.
	lease, err := acquireLibraryLease(dir, journalPublicationLease)
	if err != nil || lease == nil {
		return err
	}
	defer lease.Close()
	for _, name := range abandoned {
		info, err := dir.Lstat(name)
		if errors.Is(err, os.ErrNotExist) {
			continue
		}
		if err != nil {
			return err
		}
		if info.Mode().IsRegular() {
			if err := vault.At(dir).Remove(name); err != nil && !errors.Is(err, os.ErrNotExist) {
				return err
			}
		}
	}
	return syncDirectory(dir.Open("."))
}

func readMirrorJournal(dir *os.Root, token string) (journal, error) {
	j, err := readMirrorJournalFile(dir, token+".json")
	if err == nil && j.Token != token {
		err = fmt.Errorf("mirror journal %s: incorrect token", token)
	}
	return j, err
}

func readMirrorJournalFile(dir *os.Root, name string) (journal, error) {
	var j journal
	file, err := canvas.OpenRootedRegularFile(dir, name)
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
	if err := json.Unmarshal(b, &wire); err != nil || !coursewareStageID.MatchString(j.Token) {
		return j, fmt.Errorf("mirror journal %s: unreadable", name)
	}
	if j.CoursewareStage == "" {
		j.CoursewareStage = wire.ParseStage
	} else if wire.ParseStage != "" && wire.ParseStage != j.CoursewareStage {
		return j, fmt.Errorf("mirror journal %s: conflicting stage", name)
	}
	return j, nil
}

func (l *Library) recoverMirror(ctx context.Context, dir *os.Root, j journal) error {
	// An interrupted exclusive move can leave both journal names linked.
	if retained, err := dir.Lstat(mirrorConflictName(j)); err == nil && retained.Mode().IsRegular() {
		if active, err := dir.Lstat(j.Token + ".json"); err == nil && os.SameFile(active, retained) {
			return l.dropJournalInDir(ctx, dir, j.Token)
		}
	}
	switch j.Phase {
	case vault.FilesCommitted, vault.Indexed, vault.Cleaned:
		if j.Phase == vault.FilesCommitted {
			root, e := os.OpenRoot(l.Root)
			if e != nil {
				return e
			}
			defer root.Close()
			if e = j.Verify(root); e != nil {
				return e
			}
		}
		return l.settleMirrorInDir(ctx, dir, j, true)
	case "", vault.Prepared:
	default:
		return fmt.Errorf("unknown journal phase %q", j.Phase)
	}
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
