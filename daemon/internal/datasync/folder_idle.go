package datasync

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"maps"
	"os"
	"strings"

	"golang.org/x/text/unicode/norm"
)

// Published once, then immutable. The next round starts with a separate
// cache so foreground probes can finish without owning the transfer gate.
type folderBaseline struct {
	scope             folderScope
	video             bool
	avatar            string
	files             map[string]cachedFile
	controls, objects map[string]fileVersion
}

func (r *Result) converged() bool {
	return r != nil && !r.Partial && r.Waiting == 0 && r.Error == "" && len(r.Errors) == 0
}

func (s *Service) canProbeLocked() bool {
	c := s.cfg
	last := c.Last
	return s.idle != nil && !s.running && s.switchCancel == nil && s.seed == nil &&
		c.localExchange() && c.Auto && c.FullLibrary && !c.PendingSave && s.pendingSync == nil &&
		s.pendingRefreshLocked() == (RefreshScope{}) && last.converged()
}

func (s *Service) folderUnchanged(ctx context.Context) bool {
	s.mu.Lock()
	s.loadLocked()
	if !s.canProbeLocked() {
		s.mu.Unlock()
		return false
	}
	baseline, c, generation := s.idle, s.cfg, s.saveGeneration
	s.mu.Unlock()
	if ctx.Err() != nil {
		return false
	}
	f, err := s.folderStorage(c)
	if err != nil {
		return false
	}
	unchanged := baseline.matches(ctx, s.Roots, c, f.localFolder())
	f.close()
	s.mu.Lock()
	defer s.mu.Unlock()
	return unchanged && ctx.Err() == nil && s.idle == baseline && generation == s.saveGeneration && s.canProbeLocked()
}

func (b *folderBaseline) matches(ctx context.Context, roots Roots, c config, local *LocalFolder) bool {
	if local == nil || b.video != (c.Video != nil && *c.Video) {
		return false
	}
	scope, ok := roots.folderScope(c, local)
	scope.Library = b.scope.Library
	if !ok || scope != b.scope {
		return false
	}
	controls := local.controlVersions(ctx)
	if controls == nil || !maps.Equal(b.controls, controls) {
		return false
	}
	library, err := roots.ScanLibrary(true)
	if err != nil {
		return false
	}
	data, err := roots.scanData(b, nil)
	if err != nil {
		return false
	}
	seen := make(map[string]bool, len(b.files))
	for _, f := range append(library, data...) {
		p := norm.NFC.String(f.Path)
		if !includeSyncFile(p, c.Video) {
			continue
		}
		v, ok := b.files[p]
		if ctx.Err() != nil || !ok || seen[p] || v.Version != versionOf(nil, f.Abs, f.revision) {
			return false
		}
		seen[p] = true
	}
	if len(seen) != len(b.files) {
		return false
	}
	for h, want := range b.objects {
		if ctx.Err() != nil {
			return false
		}
		if got, err := local.version("objects/" + h); err != nil || got != want {
			return false
		}
	}
	return true
}

// Observe before reading any peer. Never establish a baseline from a second
// directory walk after publication: it could acknowledge a late arrival.
func (l *LocalFolder) controlVersions(ctx context.Context) map[string]fileVersion {
	names, err := l.devices(ctx)
	if err != nil {
		return nil
	}
	keys := []string{"library.json", "migration.json"}
	for _, name := range names {
		if strings.HasSuffix(name, ".json") {
			keys = append(keys, "devices/"+name)
		}
	}
	out := make(map[string]fileVersion, len(keys))
	for _, p := range keys {
		v, err := l.version(p)
		if errors.Is(err, os.ErrNotExist) && !strings.HasPrefix(p, "devices/") {
			continue
		}
		if err != nil || !v.reliable() {
			return nil
		}
		out[p] = v
	}
	return out
}

// The two immutable bootstrap objects are metadata, outside the working
// file inventory. Remember their verified versions and the identity of the
// initial publisher. Its live device manifest supersedes the initial one.
type bootstrapReceipt struct {
	Marker            folderMarker
	Mapping, Manifest fileVersion
	Routes            MigrationMap
	Device            string
}

func (l *LocalFolder) bootstrapVersions(m folderMarker) (bootstrapReceipt, bool) {
	a, e := l.version("objects/" + m.MappingDigest)
	if e != nil || !a.reliable() {
		return bootstrapReceipt{}, false
	}
	b, e := l.version("objects/" + m.BootstrapManifest)
	if e != nil || !b.reliable() {
		return bootstrapReceipt{}, false
	}
	return bootstrapReceipt{Marker: m, Mapping: a, Manifest: b}, true
}

func (s *Service) roundBootstrap(ctx context.Context, f *folderStorage, m folderMarker, cache *folderCache) ([]folderManifest, MigrationMap, error) {
	if cache == nil || m.Version != folderVersion {
		return s.bootstrapRecords(ctx, f, m)
	}
	versions, ok := f.localFolder().bootstrapVersions(m)
	prior := cache.Bootstrap
	if ok && prior.Marker == m && prior.Mapping == versions.Mapping && prior.Manifest == versions.Manifest && prior.Device != "" && s.validateMapping(m, prior.Routes) == nil {
		// mergeDeviceManifests reloads the full bootstrap if this slot is
		// not filled by the corresponding current device manifest.
		return []folderManifest{{Device: prior.Device}}, prior.Routes, nil
	}
	cache.Bootstrap = bootstrapReceipt{}
	manifests, mapping, err := s.bootstrapRecords(ctx, f, m)
	if err == nil && ok {
		versions.Routes = mapping
		versions.Device = manifests[0].Device
		cache.Bootstrap = versions
	}
	return manifests, mapping, err
}

// Only the publisher's own writes may amend the pre-read control set.
// Pin their versions before checking the exact bytes the round produced.
func (s *Service) finishFolder(ctx context.Context, f *folderStorage, c config, cache *folderCache, controls map[string]fileVersion, marker folderMarker, mapping MigrationMap, own string, out []byte, next map[string]folderEntry) {
	l := f.localFolder()
	if marker.Version == 0 {
		encoded, _ := json.Marshal(mapping)
		v, err := l.version("library.json")
		actual, readErr := readMarker(ctx, f)
		if err != nil || !v.reliable() || readErr != nil || actual.ID != marker.ID || actual.MappingDigest != sum(encoded) || actual.BootstrapManifest != sum(out) {
			return
		}
		if controls != nil {
			controls["library.json"] = v
		}
		if _, _, err = s.roundBootstrap(ctx, f, actual, cache); err != nil {
			return
		}
	}
	b := &folderBaseline{scope: cache.Scope, video: c.Video != nil && *c.Video, files: cache.Files, controls: controls, objects: make(map[string]fileVersion, len(cache.Files)+2)}
	complete := controls != nil && cache.Bootstrap.Marker.Version == folderVersion
	matched := 0
	for p, v := range next {
		if !includeSyncFile(p, c.Video) || v.Deleted != 0 {
			continue
		}
		record, ok := cache.Files[p]
		object := cache.Objects[v.Hash]
		if !ok || record.Hash != v.Hash || record.Version.Size != v.Size || !object.reliable() || object.Size != v.Size {
			complete = false
			continue
		}
		matched++
		b.objects[v.Hash] = object
		if strings.HasPrefix(p, "data/profile/avatar-") {
			b.avatar = strings.TrimPrefix(p, "data/")
		}
	}
	// Prune receipts for objects that are no longer represented locally.
	cache.Objects = b.objects
	cache.save(s.Roots.Data)
	if !complete || matched != len(b.files) || ctx.Err() != nil {
		return
	}
	boot := cache.Bootstrap
	b.objects[boot.Marker.MappingDigest] = boot.Mapping
	b.objects[boot.Marker.BootstrapManifest] = boot.Manifest
	v, err := l.version(own)
	if err != nil || !v.reliable() {
		return
	}
	current, err := f.get(ctx, own)
	if err != nil || !bytes.Equal(current, out) {
		return
	}
	controls[own] = v
	s.mu.Lock()
	s.idle = b
	s.mu.Unlock()
}
