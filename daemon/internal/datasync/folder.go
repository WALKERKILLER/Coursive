package datasync

// Folder transport contract: docs/specs/0023-course-folder-sync.md.
// Each device owns its manifest; objects are immutable. A WebDAV server may
// deliver them in either order. Only verified paths advance their baselines.
import (
	"bytes"
	"context"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"reflect"
	"sort"
	"strings"
	"time"

	dp "github.com/walkerkiller/coursive/daemon/internal/displayprofile"
)

const folderFormat = "coursive-folder"
const folderVersion = 5
const profilePath = "data/profile/profile.json"

type folderMarker struct {
	MigrationEpoch    uint64 `json:"migrationEpoch"`
	MappingDigest     string `json:"mappingDigest"`
	BootstrapManifest string `json:"bootstrapManifest"`
	Format            string `json:"format"`
	Version           int    `json:"version"`
	ID                string `json:"id"`
}
type folderEntry struct {
	Entry
	Clock    map[string]uint64 `json:"clock"`
	Frontier []operation       `json:"frontier,omitempty"`
}
type folderManifest struct {
	Proposal *folderMarker `json:"proposal,omitempty"`
	Format   string        `json:"format"`
	Version  int           `json:"version"`
	Library  string        `json:"library"`
	Device   string        `json:"device"`

	Files map[string]folderEntry `json:"files"`
	State json.RawMessage        `json:"state,omitempty"`
}
type folderBase struct {
	Version int                    `json:"version"`
	Library string                 `json:"library"`
	Files   map[string]folderEntry `json:"files"`
}

// New connections omit video. An existing connection keeps its
// saved video choice, including the legacy media flag on older configurations.
func (s *Service) folderVideo(requested *bool) *bool {
	if requested != nil {
		return requested
	}
	current := s.Status()
	if current.Configured {
		if current.Video != nil {
			return current.Video
		}
		return new(current.Media)
	}
	return new(false)
}

func (s *Service) configureFolder(ctx context.Context, in Settings, epoch uint64) (Status, error) {
	kind := "folder"
	if in.URL != "" {
		kind = "webdav"
		if in.Kind == "cloud" {
			kind = "cloud"
		}
	}
	if in.Kind == "cloud" && strings.TrimSpace(in.URL) == "" {
		return Status{}, errors.New("请填写云服务地址")
	}
	c := config{FullLibrary: true, Kind: kind, BridgeURL: in.BridgeURL, Auto: in.Auto, Video: s.folderVideo(in.Video)}
	pass := ""
	// Verify the destination before replacing the active configuration.
	if addr := strings.TrimSpace(in.URL); addr != "" {
		norm, folder, err := normalize(addr, in.Folder)
		if err != nil {
			return Status{}, err
		}
		c.URL, c.Folder, c.User = norm, folder, strings.TrimSpace(in.User)
		if in.Pass == nil && s.Status().Kind != kind {
			in.Pass = new(string)
		}
		pass, err = s.webdavPassword(c.URL, c.User, in.Pass)
		if err != nil {
			return Status{}, err
		}
		if kind != "cloud" {
			root, err := s.client(norm, "", c.User, pass)
			if err != nil {
				return Status{}, err
			}
			if err := root.Check(ctx); err != nil {
				return Status{}, err
			}
		}
		if pass != "" {
			if s.Seal == nil {
				return Status{}, errors.New("无法安全保存密码")
			}
			if c.Pass, err = s.Seal(pass); err != nil {
				return Status{}, err
			}
		}
	} else if strings.TrimSpace(in.LocalFolder) == "" {
		return Status{}, errors.New("请填写 NAS 的 WebDAV 地址")
	} else {
		c.LocalFolder = in.LocalFolder
	}
	s.mu.Lock()
	s.loadLocked()
	c.DeviceID = s.cfg.DeviceID
	if in.RestoreBridge && (c.BridgeURL == "" || c.URL != "" || s.cfg.Kind != "folder" || s.cfg.LocalFolder != c.LocalFolder) {
		s.mu.Unlock()
		return Status{}, errors.New("无法恢复其他同步目录的授权")
	}
	s.mu.Unlock()
	if in.BridgeURL != "" {
		if s.Seal == nil {
			return Status{}, errors.New("无法保存目录桥接凭证")
		}
		var e error
		c.BridgeToken, e = s.Seal(in.BridgeToken)
		if e != nil {
			return Status{}, e
		}
	}
	f, e := s.folderStorage(c)
	if e != nil {
		return Status{}, e
	}
	defer f.close()
	if in.RestoreBridge {
		// Refresh only this endpoint. A missing object must not strand the
		// existing replica on an expired listener while its peer is publishing.
		if _, e = readMarker(ctx, f); e != nil {
			return Status{}, e
		}
	} else if e = s.preflight(ctx, f, c); e != nil {
		return Status{}, e
	}
	if dav, ok := f.Transport.(*WebDAV); ok {
		root, err := s.client(c.URL, "", c.User, pass)
		if err != nil {
			return Status{}, err
		}
		if err = root.MkdirAll(ctx, c.Folder); err != nil {
			return Status{}, err
		}
		safe, err := dav.probePublication(ctx)
		if err != nil {
			return Status{}, err
		}
		c.BackupOnly = !safe
	}
	s.mu.Lock()
	if ctx.Err() != nil || epoch != s.epoch {
		s.mu.Unlock()
		return Status{}, context.Canceled
	}
	c.PendingSave = s.cfg.PendingSave
	c.refreshState = s.cfg.refreshState
	if s.cfg.configured() && s.cfg.targetID() == c.targetID() {
		c.Base, c.Last, c.PendingSave = s.cfg.Base, s.cfg.Last, s.cfg.PendingSave
		if in.RestoreBridge {
			c.FullLibrary, c.Auto, c.Video = s.cfg.FullLibrary, s.cfg.Auto, s.cfg.Video
		}
	} else if in.Video == nil {
		c.Video = new(false)
	}
	err := s.installConnectionLocked(c, pass)
	s.mu.Unlock()
	if err != nil {
		return Status{}, err
	}
	s.publish("sync_changed", map[string]string{"what": "folder"})
	return s.Status(), nil
}
func decodeMarker(b []byte) (folderMarker, error) {
	var m folderMarker
	if json.Unmarshal(b, &m) != nil || m.Format != folderFormat || (m.Version < 4 || m.Version > folderVersion) || (len(m.ID) != 32 && len(m.ID) != 64) {
		return m, errors.New("同步资料库格式不兼容，请升级应用或选择新的专用目录")
	}
	if _, err := hex.DecodeString(m.ID); err != nil {
		return m, errors.New("同步资料库标识无效")
	}
	return m, nil
}
func dominates(a, b map[string]uint64) bool {
	for k, n := range b {
		if a[k] < n {
			return false
		}
	}
	return true
}
func joinClock(a, b map[string]uint64) map[string]uint64 {
	out := map[string]uint64{}
	for k, n := range a {
		out[k] = n
	}
	for k, n := range b {
		if n > out[k] {
			out[k] = n
		}
	}
	return out
}

// Only files actually installed or removed can invalidate a local reader.
func (scope *RefreshScope) recordFile(p string) {
	parts := strings.Split(p, "/")
	isCanvas := len(parts) >= 6 && parts[0] == "library" && parts[1] == "spaces" && parts[3] == "canvases"
	switch {
	case strings.HasPrefix(p, "data/"):
		scope.Assistant = true
	case len(parts) == 6 && parts[0] == "library" && parts[1] == "spaces" && parts[3] == "conversations":
		scope.Library = true
		if parts[5] == "turns.jsonl" {
			scope.Assistant = true
		}
	case isCanvas:
		scope.Canvases = true
	default:
		scope.Library = true
	}
}

func (s *Service) syncFolder(ctx context.Context) (Result, error) {
	var result Result
	checkRoots, e := s.Roots.retainIdentity()
	if e != nil {
		return result, e
	}
	checkReady := func() error {
		if err := ctx.Err(); err != nil {
			return err
		}
		return checkRoots()
	}
	s.mu.Lock()
	c := s.cfg
	pending := s.pendingRefreshLocked()
	s.mu.Unlock()
	// Complete an interrupted reader refresh before scanning the next generation.
	if pending != (RefreshScope{}) {
		if err := checkReady(); err != nil {
			return result, err
		}
		if failed := s.refreshFiles(ctx, RefreshScope{}, syncIndexTimeout); failed != (RefreshScope{}) {
			return result, nil
		}
	}
	if c.BackupOnly {
		return s.backupToDAV(ctx, c)
	}
	snapshot, profileErr := s.snapshot(ctx, c.Video)
	if snapshot == nil {
		return result, profileErr
	}
	defer snapshot.close()
	local, hashes := snapshot.files, snapshot.hashes
	enabled := func(p string) bool {
		return (s.seed == nil || strings.HasPrefix(p, "library/")) && includeSyncFile(p, c.Video) && !(profileErr != nil && strings.HasPrefix(p, "data/profile/"))
	}
	var f *folderStorage
	if s.seed != nil {
		f = &folderStorage{s.seed}
	} else {
		var e error
		f, e = s.folderStorage(c)
		if e != nil {
			return result, e
		}
	}
	if s.seed == nil {
		defer f.close()
	}
	marker, e := s.probe(ctx, f)
	if e != nil {
		return result, e
	}
	if marker.Version == 0 && len(c.Base) > 0 {
		return result, errMissingMarker
	}
	basePath := filepath.Join(s.Roots.Data, c.baseName(marker.ID))

	base := folderBase{Version: folderVersion, Library: marker.ID, Files: map[string]folderEntry{}}
	if b, err := c.readBase(s.Roots.Data, marker.ID); err == nil {
		var saved *folderBase
		if json.Unmarshal(b, &saved) != nil || saved == nil || saved.Library != marker.ID || saved.Files == nil {
			return result, fmt.Errorf("本机同步记录损坏，请从备份恢复：%s", basePath)
		}
		base = *saved
	} else if !errors.Is(err, os.ErrNotExist) {
		return result, fmt.Errorf("无法读取本机同步记录：%w", err)
	}
	if marker.Version == 0 && len(base.Files) > 0 {
		return result, errMissingMarker
	}
	cloud, _ := f.Transport.(*CloudTransport)
	if cloud != nil {
		if e := cloud.begin(ctx, s.Cloud, marker.ID, c.targetID()); e != nil {
			return result, e
		}
	}
	manifests, mapping, e := s.bootstrapRecords(ctx, f, marker)
	if errors.Is(e, os.ErrNotExist) {
		return Result{Partial: true, Waiting: 1}, nil
	}
	if e != nil {
		return result, e
	}
	if e = s.translate(&base, mapping, hashes); e != nil {
		return result, e
	}
	names, e := f.devices(ctx)
	if e != nil {
		return result, e
	}
	sort.Strings(names)
	for _, name := range names {
		if !strings.HasSuffix(name, ".json") || strings.Contains(name, "sync-conflict") || !validFolderPath(name) {
			continue
		}
		b, e := f.get(ctx, "devices/"+name)
		if e != nil {
			return result, e
		}
		var m folderManifest
		if json.Unmarshal(b, &m) != nil || m.Format != folderFormat || (m.Version < 4 || m.Version > folderVersion) || m.Library != marker.ID {
			return result, errors.New("设备清单格式不兼容或传输尚未完成，请稍后重试")
		}
		if m.Files == nil || m.Device == "" || m.Device+".json" != name {
			return result, errors.New("设备清单标识无效")
		}
		if m.Version != folderVersion {
			if len(mapping.Paths) == 0 {
				return result, errLineage
			}
			continue // A v4 peer must join from the verified bootstrap first.
		}
		if len(manifests) > 0 && manifests[0].Device == m.Device {
			manifests[0] = m
		} else {
			manifests = append(manifests, m)
		}
	}

	combined := map[string]folderEntry{}
	for _, m := range manifests {
		for p, v := range m.Files {
			if _, ok := s.Roots.Abs(p); !ok || !portablePath(p) {
				return result, fmt.Errorf("无效的同步路径：%s", p)
			}
			if err := validateClocks(v); err != nil {
				return result, fmt.Errorf("%s: %w", p, err)
			}
			if enabled(p) {
				combined[p] = combine(combined[p], v)
			}
		}
	}
	if err := s.Roots.checkLibraryBaseline(base.Files, local); err != nil {
		return result, err
	}
	unavailable := map[string]error{}
	paths := map[string]bool{}
	for p, old := range base.Files {
		if enabled(p) {
			combined[p] = combine(combined[p], old)
			paths[p] = true
		}
	}
	for p := range combined {
		paths[p] = true
	}
	for p := range local {
		paths[p] = true
	}
	if err := validatePortableNames(paths); err != nil {
		return result, err
	}
	var listed map[string]bool
	if saf, ok := f.Transport.(*AndroidSAF); ok {
		listed, e = saf.objects(ctx)
		if e != nil {
			return result, e
		}
	}
	verified := map[string]bool{}
	if cloud != nil {
		verified, e = cloud.objects(ctx, local, hashes)
		if e != nil {
			return result, e
		}
		listed = map[string]bool{}
	}
	checked := 0
	for p := range paths {
		if checked%50 == 0 {
			s.setProgress(&Progress{Step: "校验并上传文件", Done: checked, Total: len(paths), Bytes: result.Bytes})
		}
		checked++
		if err := checkReady(); err != nil {
			return result, err
		}
		lf, present := local[p]
		old, known := base.Files[p]
		h := hashes[p]
		if present && !verified[h] {
			uploaded, err := s.ensureObject(ctx, f, lf, h, listed)
			if err != nil {
				return result, fmt.Errorf("%s (%s): %w", p, hashPrefix(h), err)
			}
			if uploaded {
				result.Uploaded++
				result.Bytes += lf.Size
			}
			verified[h] = true
		}
		if !known && h != "" && h == combined[p].Hash && combined[p].Deleted == 0 {
			continue
		}
		changed := known && (present != (old.Deleted == 0) || present && h != old.Hash) || !known && present
		if !changed {
			continue
		}
		clock := joinClock(old.Clock, nil)
		clock[c.DeviceID]++
		v := folderEntry{Entry: Entry{Hash: h}, Clock: clock}
		if present {
			v.Size = lf.Size
			v.MTime = lf.ModTime.UnixMilli()
			if p == profilePath {
				_, profile, err := dp.ReadLocal(lf.Abs, dp.Document)
				if err != nil {
					return result, err
				}
				if profile.UpdatedAt == dp.AdoptedVersion {
					// A cache adoption can seed an empty exchange. Any observed user
					// edit or removal wins, even when this device has a newer clock.
					if peer := combined[p]; peer.Deleted != 0 || (peer.Hash != "" && peer.MTime > dp.AdoptedVersion) {
						continue
					}
					v.MTime = dp.AdoptedVersion
				}
			}
		} else {
			v.MTime = time.Now().UnixMilli()
			v.Deleted = v.MTime
		}

		combined[p] = combine(combined[p], v)
	}
	if err := validateFolderTransfer(combined, hashes); err != nil {
		return result, err
	}
	s.setProgress(&Progress{Step: "接收并校验文件", Bytes: result.Bytes})
	records := map[string]folderEntry{}
	for p, v := range combined {
		if len(v.Frontier) < 2 {
			continue
		}
		old := base.Files[p]
		if old.Hash != "" && old.Hash == hashes[p] && reflect.DeepEqual(old.Frontier, v.Frontier) {
			combined[p] = old
		} else {
			records[p] = v
		}
	}
	if err := s.mergeFolderRecords(ctx, f, records, unavailable); err != nil {
		return result, err
	}
	for p, v := range records {
		combined[p] = v
	}
	if err := validateFolderTransfer(combined, hashes); err != nil {
		return result, err
	}
	// Stage and verify every incoming file before changing any working files.
	stage, e := os.MkdirTemp(s.Roots.Data, "folder-stage-")
	if e != nil {
		return result, e
	}
	defer os.RemoveAll(stage)
	staged := map[string]string{}
	stageObject := func(entry Entry) error {
		if staged[entry.Hash] != "" {
			return nil
		}
		r, err := f.open(ctx, "objects/"+entry.Hash)
		if err != nil {
			return err
		}
		defer r.Close()
		p := filepath.Join(stage, entry.Hash)
		w, err := os.Create(p)
		if err != nil {
			return err
		}
		err = copyVerified(ctx, w, r, entry.Size, entry.Hash)
		if closeErr := w.Close(); err == nil {
			err = closeErr
		}
		if err != nil {
			os.Remove(p)
			return err
		}
		staged[entry.Hash] = p
		return nil
	}
	// The selected profile owns its image. Concurrent edits may keep a photo
	// that a different device has already retired.
	if doc, ok := combined[profilePath]; ok && doc.Deleted == 0 {
		source := local[profilePath].Abs
		if doc.Hash != hashes[profilePath] {
			if err := stageObject(doc.Entry); err != nil {
				unavailable[profilePath] = fmt.Errorf("%s: %w", profilePath, err)
			}
			source = staged[doc.Hash]
		}
		if unavailable[profilePath] == nil {
			if err := selectProfileImage(ctx, f, source, c.DeviceID, stage, combined, staged, unavailable); err != nil {
				return result, err
			}
			if err := validateFolderTransfer(combined, hashes); err != nil {
				return result, err
			}
		}
	}
	projected := map[string]folderEntry{}
	next := map[string]folderEntry{}
	retain := func(p string, cause error) {
		unavailable[p] = cause
		if errors.Is(cause, os.ErrNotExist) {
			result.Waiting++
		} else {
			result.Errors = append(result.Errors, cause.Error())
		}
		result.Partial = true
		if old, ok := base.Files[p]; ok {
			next[p] = old
		}
		if h := hashes[p]; h != "" {
			projected[p] = folderEntry{Entry: Entry{Hash: h}}
		} else {
			delete(projected, p)
		}
	}
	for p, v := range combined {
		err := unavailable[p]
		if err == nil && v.Deleted == 0 && v.Hash != hashes[p] {
			if cause := stageObject(v.Entry); cause != nil {
				err = fmt.Errorf("%s (%s): %w", p, hashPrefix(v.Hash), cause)
			}
		}
		if err != nil {
			if ctx.Err() != nil {
				return result, ctx.Err()
			}
			retain(p, err)
			continue
		}
		if strings.HasPrefix(p, "data/profile/avatar-") && v.Deleted == 0 && staged[v.Hash] != "" {
			if _, _, err := dp.ReadLocal(staged[v.Hash], filepath.Base(p)); err != nil {
				retain(p, fmt.Errorf("%s: %w", p, err))
				continue
			}
		}
		projected[p] = v
	}
	source := func(p string) string {
		if lf, ok := local[p]; ok && hashes[p] == projected[p].Hash {
			return lf.Abs
		}
		return staged[projected[p].Hash]
	}
	// A retained old index can temporarily disagree with a valid incoming
	// index. Defer its dependent change while independent paths progress.
	for {
		err := validateIndexes(marker.ID, projected, source)
		if err == nil {
			break
		}
		if result.Waiting > 0 && len(result.Errors) == 0 {
			// A graph that depends on bytes still in flight cannot be committed.
			return result, nil
		}
		var conflict *indexConflict
		if !errors.As(err, &conflict) {
			return result, err
		}
		left, right := unavailable[conflict.left] != nil, unavailable[conflict.right] != nil
		if left == right {
			return result, err
		}
		p := conflict.left
		if left {
			p = conflict.right
		}
		retain(p, err)
	}
	keys := make([]string, 0, len(combined))
	for p := range combined {
		if unavailable[p] == nil {
			keys = append(keys, p)
		}
	}
	// Publish new image bytes before their profile, then retire the old image.
	retireAvatar := func(p string) bool { return strings.HasPrefix(p, "data/profile/avatar-") && combined[p].Deleted != 0 }
	sort.Slice(keys, func(i, j int) bool {
		a, b := keys[i], keys[j]
		if retireAvatar(a) != retireAvatar(b) {
			return !retireAvatar(a)
		}
		return a < b
	})
	if result.Waiting > 0 {
		s.setProgress(&Progress{Step: "等待剩余对象到达", Phase: "waiting", Total: result.Waiting})
	}
	sort.Strings(result.Errors)
	arrived := installedFiles{paths: map[string]bool{}}
	checkMarker := func() error {
		if marker.Version != folderVersion {
			return nil
		}
		current, err := readMarker(ctx, f)
		if err != nil {
			return err
		}
		if current.Version == 0 {
			return errMissingMarker
		}
		if current != marker {
			return errLineage
		}
		return nil
	}
	if err := checkMarker(); err != nil {
		return result, err
	}

	s.setProgress(&Progress{Step: "写入本地文件", Bytes: result.Bytes})
	func() {
		defer func() { s.recordArrivals(arrived, checkRoots) }()
		e = s.commitEntities(ctx, snapshot, keys, combined, staged, next, base.Files, &result, &arrived, checkReady)
	}()
	changed := arrived.RefreshScope != (RefreshScope{})
	if changed {
		s.setProgress(&Progress{Step: "已校验落盘", Phase: "installed", Bytes: result.Bytes})
	}
	var failed RefreshScope
	if checkRoots() == nil {
		// Even a partial apply must refresh the index; cancellation must not hide
		// already installed files. The original error still reaches the caller.
		failed = s.refreshFiles(ctx, RefreshScope{}, syncIndexTimeout)
	}
	if e != nil {
		result.Partial = result.Partial || changed
		return result, e
	}
	if err := checkReady(); err != nil {
		result.Partial = result.Partial || changed
		return result, err
	}
	if failed.Library {
		result.Phase = "indexing"
		// Course state can only be merged after lecture identities are indexed.
		return result, nil
	}

	mergeState := s.MergeLearningState
	if mergeState == nil {
		mergeState = s.MergeState
	}
	if mergeState != nil && !result.Partial {
		s.setProgress(&Progress{Step: "合并学习记录", Bytes: result.Bytes})
		for _, m := range manifests {
			if len(m.State) == 0 {
				continue
			}
			did, err := mergeState(ctx, m.State)
			if err != nil {
				return result, err
			}
			// MergeLearningState writes the index and notifies its readers
			// directly. Only the legacy state adapter relies on Changed.
			if did && s.MergeLearningState == nil {
				if s.refreshFiles(ctx, RefreshScope{Library: true}, syncIndexTimeout).Library {
					return result, nil
				}
			}
		}
	}
	s.setProgress(&Progress{Step: "发布设备清单", Bytes: result.Bytes})
	exportState := s.LearningState
	if exportState == nil {
		exportState = s.State
	}
	var state json.RawMessage
	if exportState != nil {
		state, e = exportState(ctx)
		if e != nil {
			return result, e
		}
	}
	if err := checkReady(); err != nil {
		result.Partial = result.Partial || changed
		return result, err
	}
	manifest := folderManifest{Format: folderFormat, Version: folderVersion, Library: marker.ID, Device: c.DeviceID, Files: next, State: state}
	// Keep previously published entries available while their paths are suspended.
	for _, m := range manifests {
		if m.Device == c.DeviceID {
			for p, v := range m.Files {
				if !enabled(p) {
					manifest.Files[p] = v
				}
			}
		}
	}
	out, err := json.Marshal(manifest)
	if err != nil {
		return result, err
	}
	if int64(len(out)) > folderRecordLimit {
		return result, errors.New("同步清单过大")
	}
	if marker.Version < folderVersion && result.Partial {
		return result, errors.New("首次发布需要完整同步")
	}
	if err := checkMarker(); err != nil {
		return result, err
	}
	own := "devices/" + c.DeviceID + ".json"
	previous, readErr := f.get(ctx, own)
	if readErr != nil && !os.IsNotExist(readErr) {
		return result, readErr
	}
	if !bytes.Equal(out, previous) {
		if e = f.put(ctx, own, bytes.NewReader(out)); e != nil {
			return result, e
		}
	}
	if marker.Version < folderVersion {
		if err := s.publishBootstrap(ctx, f, marker, mapping, manifest); err != nil {
			return result, err
		}
	}
	// Preserve the last observed video operations across an opt-out.
	for p, v := range next {
		base.Files[p] = v
	}
	if err := checkReady(); err != nil {
		result.Partial = result.Partial || changed
		return result, err
	}
	b, _ := json.Marshal(base)
	if e = writeFile(basePath, time.Time{}, func(w *os.File) error { _, e := w.Write(b); return e }); e != nil {
		return result, e
	}
	s.mu.Lock()
	if ctx.Err() != nil {
		s.mu.Unlock()
		return result, ctx.Err()
	}
	s.cfg.BoundTarget = c.targetID()
	s.cfg.Base = make(map[string]Entry, len(base.Files))
	for p, v := range base.Files {
		s.cfg.Base[p] = v.Entry
	}
	s.mu.Unlock()
	if profileErr != nil {
		result.Errors = append(result.Errors, profileErr.Error())
		result.Partial = true
	}
	if len(result.Errors) > 0 {
		return result, errors.New(result.Errors[0])
	}
	if cloud != nil && !result.Partial && result.Waiting == 0 && failed == (RefreshScope{}) {
		if err := s.acknowledgeCloud(ctx, cloud.round); err != nil {
			return result, err
		}
	}
	return result, nil
}
