package datasync

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"os"
	"path/filepath"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/spaces"
)

// UpgradePeer is only used before opening the first generation. Reads have
// no authority to change the remote, the original data root or its baseline.
type UpgradePeer struct {
	cfg     config
	service *Service
	marker  folderMarker
}

func (s *Service) ProbeUpgrade(ctx context.Context, lineage string) (*UpgradePeer, error) {
	s.mu.Lock()
	s.loadLocked()
	cfg := s.cfg
	s.mu.Unlock()
	if !cfg.configured() || !cfg.Auto || !cfg.FullLibrary {
		return nil, nil
	}
	f, e := s.folderStorage(cfg)
	if e != nil {
		return nil, e
	}
	defer f.close()
	marker, e := readMarker(ctx, f)
	if e != nil {
		return nil, e
	}
	if marker.Version == 0 {
		return nil, nil
	}
	if lineage != "" && marker.ID != lineage {
		return nil, errLineage
	}
	if marker.Version == folderVersion {
		if _, _, e = s.bootstrapRecords(ctx, f, marker); e != nil {
			return nil, e
		}
	}
	return &UpgradePeer{cfg, s, marker}, nil
}

func (p *UpgradePeer) ID() string   { return p.marker.ID }
func (p *UpgradePeer) Native() bool { return p.marker.Version == folderVersion }

type readOnlyExchange struct {
	remote *folderStorage
	local  *LocalFolder
}

func (r *readOnlyExchange) close() { r.remote.close(); r.local.close() }
func (r *readOnlyExchange) open(ctx context.Context, name string) (io.ReadCloser, error) {
	file, e := r.local.open(ctx, name)
	if !os.IsNotExist(e) {
		return file, e
	}
	return r.remote.open(ctx, name)
}
func (r *readOnlyExchange) devices(ctx context.Context) ([]string, error) {
	return r.remote.devices(ctx)
}
func (r *readOnlyExchange) put(ctx context.Context, name string, data io.Reader) error {
	return r.local.put(ctx, name, data)
}
func (r *readOnlyExchange) create(ctx context.Context, name string, data []byte) error {
	return r.local.create(ctx, name, data)
}

type joinedBase struct {
	Original string     `json:"original"`
	Base     folderBase `json:"base"`
}

const joinedReceipt = "migration/replication.json"

func (p *UpgradePeer) Join(ctx context.Context, shadow string, mapping *MigrationMap) error {
	if !p.Native() || mapping.Library != p.ID() {
		return errLineage
	}
	dir, e := os.MkdirTemp(filepath.Dir(shadow), ".join-")
	if e != nil {
		return e
	}
	defer os.RemoveAll(dir)
	name := "library-base-" + p.ID() + ".json"
	current, e := os.ReadFile(filepath.Join(p.service.Roots.Data, name))
	if e != nil && !os.IsNotExist(e) {
		return e
	}
	if len(current) > 0 {
		if e = os.WriteFile(filepath.Join(dir, name), current, 0600); e != nil {
			return e
		}
	}
	remote, e := p.service.folderStorage(p.cfg)
	if e != nil {
		return e
	}
	cache, e := os.OpenRoot(dir)
	if e != nil {
		remote.close()
		return e
	}
	overlay := &readOnlyExchange{remote, &LocalFolder{cache}}
	defer overlay.close()
	svc := &Service{Roots: Roots{Library: shadow, Data: dir}, cfg: p.cfg, loaded: true, Mapping: mapping, seed: overlay}
	res, e := svc.syncFolder(ctx)
	if e != nil {
		return e
	}
	if res.Partial {
		return errors.New("incomplete peer generation")
	}
	b, e := os.ReadFile(filepath.Join(dir, name))
	if e != nil {
		return e
	}
	record := joinedBase{Original: sum(current)}
	if e = json.Unmarshal(b, &record.Base); e != nil {
		return e
	}
	// Do not discard the agent and profile baseline during a library-only join.
	if len(current) > 0 {
		var before folderBase
		if e = json.Unmarshal(current, &before); e != nil {
			return e
		}
		for k, v := range before.Files {
			if len(k) > 5 && k[:5] == "data/" {
				record.Base.Files[k] = v
			}
		}
	}
	dst, e := os.OpenRoot(shadow)
	if e != nil {
		return e
	}
	defer dst.Close()
	return spaces.Write(dst, joinedReceipt, record)
}

// Commit the joined baseline only after the shadow is the active directory.
// Replay is safe when a process exits before publishing its device record.
func (s *Service) AdoptJoinedBase() (bool, error) {
	root, e := os.OpenRoot(s.Roots.Library)
	if e != nil {
		return false, e
	}
	defer root.Close()
	var record joinedBase
	if e = spaces.Read(root, joinedReceipt, &record); os.IsNotExist(e) || errors.Is(e, os.ErrNotExist) {
		return false, nil
	} else if e != nil {
		return false, e
	}
	f, e := spaces.Inspect(root)
	if e != nil {
		return false, e
	}
	if record.Base.Library != f.LibraryID || record.Base.Version != folderVersion || !portablePath(f.LibraryID) {
		return false, errLineage
	}
	name := filepath.Join(s.Roots.Data, "library-base-"+f.LibraryID+".json")
	old, e := os.ReadFile(name)
	if e != nil && !os.IsNotExist(e) {
		return false, e
	}
	if sum(old) != record.Original {
		return false, nil
	}
	b, e := json.Marshal(record.Base)
	if e != nil {
		return false, e
	}
	if e = writeFile(name, time.Time{}, func(file *os.File) error { _, e := io.Copy(file, bytes.NewReader(b)); return e }); e != nil {
		return false, e
	}
	return true, s.MarkPending()
}
