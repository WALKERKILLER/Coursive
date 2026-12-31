package bootstrap

import (
	"crypto/rand"
	"errors"
	"log/slog"
	"os"
	"path/filepath"

	"github.com/walkerkiller/coursive/daemon/internal/datasync"
	"github.com/walkerkiller/coursive/daemon/internal/vault/filecommit"
)

// The journal holds the connection that a join replaces, or nothing when the
// device had none. While it exists the join is not committed: startup restores
// the original library and connection together. Retiring it commits the join.
func (h *DaemonHost) joinJournal() string { return h.connection() + ".before-join" }
func (h *DaemonHost) connection() string  { return filepath.Join(h.opts.DataDir, "sync.json") }
func (h *DaemonHost) prior() string       { return h.root + ".before-join" }

func present(name string) (bool, error) {
	_, e := os.Lstat(name)
	if errors.Is(e, os.ErrNotExist) {
		return false, nil
	}
	return e == nil, e
}

func (h *DaemonHost) recoverJoin() error {
	prior, e := present(h.prior())
	if e != nil {
		return e
	}
	current, e := present(h.root)
	if e != nil {
		return e
	}
	pending, e := present(h.joinJournal())
	if e != nil {
		return e
	}
	if prior && current && !pending {
		return h.retirePrior()
	}
	if prior {
		if current {
			// Never activated, so it holds only what was staged.
			discard := filepath.Join(filepath.Dir(h.root), ".coursive-join-"+rand.Text())
			if e = os.Rename(h.root, discard); e != nil {
				return e
			}
			defer os.RemoveAll(discard)
		}
		if e = os.Rename(h.prior(), h.root); e != nil {
			return e
		}
	}
	return h.restoreConnection()
}

// Free the fixed name for the next join. The library itself is kept.
func (h *DaemonHost) retirePrior() error {
	e := os.Rename(h.prior(), h.prior()+"-"+rand.Text())
	if errors.Is(e, os.ErrNotExist) {
		return nil
	}
	return e
}

func (h *DaemonHost) setAsideConnection() error {
	b, e := os.ReadFile(h.connection())
	if e != nil && !errors.Is(e, os.ErrNotExist) {
		return e
	}
	if e = filecommit.WriteFile(h.joinJournal(), b, 0600); e != nil {
		return e
	}
	return h.dropConnection()
}

func (h *DaemonHost) dropConnection() error {
	if e := os.Remove(h.connection()); e != nil && !errors.Is(e, os.ErrNotExist) {
		return e
	}
	return nil
}

func (h *DaemonHost) restoreConnection() error {
	b, e := os.ReadFile(h.joinJournal())
	if errors.Is(e, os.ErrNotExist) {
		return nil
	}
	if e != nil {
		return e
	}
	if len(b) == 0 {
		e = h.dropConnection()
	} else {
		e = filecommit.WriteFile(h.connection(), b, 0600)
	}
	if e != nil {
		return e
	}
	return os.Remove(h.joinJournal())
}

func (h *DaemonHost) adopt(c datasync.Candidate) error {
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.state.State != "active" || h.ctx.Err() != nil {
		return datasync.ErrBusy
	}
	epoch := h.state.Epoch
	h.state.State = "upgrading"
	h.state.Kind = ""
	h.state.Stage = "joining"
	h.state.Operation = rand.Text()
	h.bus.Publish("upgrade", h.state)
	h.wait.Go(func() {
		// A successful join moves the staged copy, so only a failed one leaves it.
		defer os.RemoveAll(c.Root)
		if !h.quiesce() {
			return
		}
		e := h.installJoin(c, epoch+1)
		if e == nil {
			return
		}
		// An incomplete rollback waits for the next start instead of opening
		// the wrong library or losing the connection.
		if pending, err := present(h.joinJournal()); err != nil || pending {
			h.failed(errors.Join(e, err), false)
			return
		}
		if _, err := os.Stat(h.root); err == nil {
			if err = h.activate(epoch+1, false, e.Error()); err == nil {
				return
			} else {
				e = errors.Join(e, err)
			}
		}
		h.failed(e, false)
	})
	return nil
}

func (h *DaemonHost) installJoin(c datasync.Candidate, epoch uint64) error {
	if c.Automatic && !(datasync.Roots{Library: h.root, Data: h.opts.DataDir}).Blank() {
		return datasync.ErrConfirmJoin
	}
	if e := h.retirePrior(); e != nil {
		return e
	}
	parent, e := os.OpenRoot(filepath.Dir(h.root))
	if e != nil {
		return e
	}
	defer parent.Close()
	base, prior := filepath.Base(h.root), filepath.Base(h.prior())
	if e = h.setAsideConnection(); e != nil {
		return errors.Join(e, h.restoreConnection())
	}
	if e = filecommit.MoveNew(parent, base, prior); e != nil {
		return errors.Join(e, h.restoreConnection())
	}
	if e = filecommit.MoveNew(parent, filepath.Base(c.Root), base); e == nil {
		if e = h.commitJoin(c, epoch); e == nil {
			if err := h.retirePrior(); err != nil {
				slog.Warn("rename the library kept from before a join", "err", err)
			}
			return nil
		}
		if rollback := os.Rename(h.root, c.Root); rollback != nil {
			return errors.Join(e, rollback)
		}
	}
	return errors.Join(e, h.restoreConnection(), filecommit.MoveNew(parent, prior, base))
}

// The journal is retired before the joined library opens. A learner can edit
// it from then on, so a later start must never discard it.
func (h *DaemonHost) commitJoin(c datasync.Candidate, epoch uint64) error {
	if e := c.Connect(); e != nil {
		return e
	}
	kept := h.joinJournal() + "-" + rand.Text()
	if e := os.Rename(h.joinJournal(), kept); e != nil {
		return e
	}
	if e := h.activate(epoch, true, ""); e != nil {
		return errors.Join(e, os.Rename(kept, h.joinJournal()))
	}
	return nil
}
