package datasync

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"

	"golang.org/x/text/unicode/norm"
)

// Unsent is what this device has changed since the last completed sync. It
// needs no connection, so an offline device can still say what waits for it.
type Unsent struct {
	// Known is false before the first sync or while the library is unreadable.
	Known bool `json:"known"`
	// Items counts canvases, conversations and material entries, not files.
	Items int `json:"items"`
}

// Unsent compares this device with the inventory both sides last agreed on.
func (s *Service) Unsent(ctx context.Context) (Unsent, error) {
	s.mu.Lock()
	s.loadLocked()
	c := s.cfg
	s.mu.Unlock()
	if !c.configured() {
		return Unsent{}, ErrNotConfigured
	}
	base, ok := s.lastBase(c)
	if !ok {
		return Unsent{}, nil
	}
	files, err := s.Roots.ScanLibrary(true)
	if err != nil {
		return Unsent{}, nil
	}
	data, err := s.Roots.ScanData()
	if err != nil {
		return Unsent{}, nil
	}
	present, changed := map[string]bool{}, map[string]bool{}
	for _, f := range append(files, data...) {
		if err := ctx.Err(); err != nil {
			return Unsent{}, err
		}
		p := norm.NFC.String(f.Path)
		if !includeSyncFile(p, c.Video) {
			continue
		}
		present[p] = true
		if changed[syncItem(p)] {
			continue
		}
		old, known := base.Files[p]
		same := known && old.Deleted == 0 && old.Size == f.Size
		if same && old.MTime != f.ModTime.UnixMilli() {
			// Received files and restored backups can keep other times.
			digest, err := hashFile(f.Abs)
			if err != nil {
				return Unsent{}, nil
			}
			same = digest == old.Hash
		}
		if !same {
			changed[syncItem(p)] = true
		}
	}
	for p, old := range base.Files {
		if old.Deleted == 0 && !present[p] && includeSyncFile(p, c.Video) {
			changed[syncItem(p)] = true
		}
	}
	return Unsent{Known: true, Items: len(changed)}, nil
}

// lastBase finds the newest inventory of this connection. The library behind
// it is named by the other side, which may be offline.
func (s *Service) lastBase(c config) (folderBase, bool) {
	var base folderBase
	entries, err := os.ReadDir(s.Roots.Data)
	if err != nil {
		return base, false
	}
	prefix, suffix, _ := strings.Cut(c.baseName("*"), "*")
	var newest os.FileInfo
	for _, e := range entries {
		if !e.Type().IsRegular() || !strings.HasPrefix(e.Name(), prefix) || !strings.HasSuffix(e.Name(), suffix) {
			continue
		}
		if info, err := e.Info(); err == nil && (newest == nil || info.ModTime().After(newest.ModTime())) {
			newest = info
		}
	}
	if newest == nil {
		return base, false
	}
	b, err := os.ReadFile(filepath.Join(s.Roots.Data, newest.Name()))
	return base, err == nil && json.Unmarshal(b, &base) == nil && base.Files != nil
}

// syncItem names what a learner would call one thing: a canvas, conversation
// or material entry, or the assistant's or profile data as a whole.
func syncItem(p string) string {
	depth := 5 // library/spaces/<space>/<kind>/<item>
	if strings.HasPrefix(p, "data/") {
		depth = 2
	}
	parts := strings.Split(p, "/")
	return strings.Join(parts[:min(len(parts), depth)], "/")
}
