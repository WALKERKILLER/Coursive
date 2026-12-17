package datasync

// Folder transport contract: docs/specs/0023-course-folder-sync.md.
// Each device owns its manifest; objects are immutable. A WebDAV server may
// deliver them in either order. Only verified paths advance their baselines.
import (
	"bytes"
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path"
	"path/filepath"
	"reflect"
	"sort"
	"strings"
	"time"

	dp "github.com/walkerkiller/coursive/daemon/internal/displayprofile"
	"github.com/walkerkiller/coursive/daemon/internal/library"
)

const folderFormat = "coursive-folder"
const folderVersion = 4
const profilePath = "data/profile/profile.json"

type folderMarker struct {
	LegacyManifest string `json:"legacy_manifest,omitempty"`
	Format         string `json:"format"`
	Version        int    `json:"version"`
	ID             string `json:"id"`
}
type folderEntry struct {
	Entry
	Clock    map[string]uint64 `json:"clock"`
	Frontier []operation       `json:"frontier,omitempty"`
}
type folderManifest struct {
	Format  string `json:"format"`
	Version int    `json:"version"`
	Library string `json:"library"`
	Device  string `json:"device"`

	Files map[string]folderEntry `json:"files"`
	State json.RawMessage        `json:"state,omitempty"`
}
type folderBase struct {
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

func (s *Service) configureFolder(ctx context.Context, in Settings) (Status, error) {
	kind := "folder"
	if in.URL != "" {
		kind = "webdav"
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
		pass, err = s.webdavPassword(c.URL, c.User, in.Pass)
		if err != nil {
			return Status{}, err
		}
		root, err := s.client(norm, "", c.User, pass)
		if err != nil {
			return Status{}, err
		}
		if err := root.Check(ctx); err != nil {
			return Status{}, err
		}
		if err := root.MkdirAll(ctx, folder); err != nil {
			return Status{}, err
		}
		dir, err := s.client(norm, folder, c.User, pass)
		if err != nil {
			return Status{}, err
		}
		if err := dir.CheckWrite(ctx, "objects/write-check"); err != nil {
			return Status{}, err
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
	if _, e = exchangeMarker(ctx, f); e != nil {
		return Status{}, e
	}
	empty := sha256.Sum256(nil)
	if err := f.put(ctx, "objects/"+hex.EncodeToString(empty[:]), bytes.NewReader(nil)); err != nil {
		return Status{}, err
	}
	s.mu.Lock()
	c.refreshState = s.cfg.refreshState
	if s.cfg.configured() && s.cfg.LocalFolder == c.LocalFolder && s.cfg.URL == c.URL && (c.URL == "" || s.cfg.Folder == c.Folder && s.cfg.User == c.User) {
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
	if json.Unmarshal(b, &m) != nil || m.Format != folderFormat || (m.Version < 2 || m.Version > folderVersion) || len(m.ID) != 32 {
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
	lectureMeta, _ := path.Match("library/courses/*/*/"+library.LectureCanvasMetaFile, p)
	switch {
	case strings.HasPrefix(p, "data/"):
		scope.Assistant = true
	case strings.HasPrefix(p, "library/notebooks/"), lectureMeta:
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
	f, e := s.folderStorage(c)
	if e != nil {
		return result, e
	}
	defer f.close()
	marker, e := exchangeMarker(ctx, f)
	if e != nil {
		return result, e
	}
	basePath := filepath.Join(s.Roots.Data, "library-base-"+marker.ID+".json")
	firstExchange := false
	base := folderBase{Library: marker.ID, Files: map[string]folderEntry{}}
	if b, err := os.ReadFile(basePath); err == nil {
		var saved *folderBase
		if json.Unmarshal(b, &saved) != nil || saved == nil || saved.Library != marker.ID || saved.Files == nil {
			return result, fmt.Errorf("本机同步记录损坏，请从备份恢复：%s", basePath)
		}
		base = *saved
	} else if !errors.Is(err, os.ErrNotExist) {
		return result, fmt.Errorf("无法读取本机同步记录：%w", err)
	} else {
		firstExchange = true
	}
	manifests := []folderManifest{}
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
		if json.Unmarshal(b, &m) != nil || m.Format != folderFormat || (m.Version < 2 || m.Version > folderVersion) || m.Library != marker.ID {
			return result, errors.New("设备清单格式不兼容或传输尚未完成，请稍后重试")
		}
		if m.Files == nil || m.Device == "" || m.Device+".json" != name {
			return result, errors.New("设备清单标识无效")
		}
		if m.Version == 2 {
			if err := s.migrateManifest(ctx, f, &m); err != nil {
				return result, err
			}
		}
		manifests = append(manifests, m)
	}

	var profileErr error
	enabled := func(p string) bool {
		return includeSyncFile(p, c.Video) && !(profileErr != nil && strings.HasPrefix(p, "data/profile/"))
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
	local, hashes, e := s.localFilesScoped(ctx, true, func(file File) bool { return enabled(file.Path) })
	if errors.Is(e, errProfileUnavailable) {
		// Suspend both sides of this profile. Missing bytes cannot establish a deletion.
		profileErr = e
		for p := range combined {
			if !enabled(p) {
				delete(combined, p)
			}
		}
	} else if e != nil {
		return result, e
	}
	if err := s.Roots.checkLibraryBaseline(base.Files, local); err != nil {
		return result, err
	}
	unavailable := map[string]error{}
	if marker.LegacyManifest != "" {
		if err := s.adoptWebDAV(ctx, f, marker.LegacyManifest, enabled, combined, hashes, unavailable); err != nil {
			return result, err
		}
	}
	if firstExchange {
		if err := s.importLegacyBaseline(ctx, f, marker.ID, local, base.Files); err != nil {
			return result, err
		}
	}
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
	verified := map[string]bool{}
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
			uploaded, err := s.ensureObject(ctx, f, lf, h)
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
		result.Errors = append(result.Errors, cause.Error())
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
		err := validateIndexes(projected, source)
		if err == nil {
			break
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
	sort.Strings(result.Errors)
	var arrived RefreshScope

	s.setProgress(&Progress{Step: "写入本地文件", Bytes: result.Bytes})
	destinations := map[string]string{}
	for _, p := range keys {
		root := s.Roots.Library
		if strings.HasPrefix(p, "data/") {
			root = s.Roots.Data
		}
		rel := strings.SplitN(p, "/", 2)[1]
		abs, err := portableDestination(root, rel)
		if err != nil {
			return result, err
		}
		if err := safeWorkingPath(abs, root); err != nil {
			return result, err
		}
		destinations[p] = abs
	}
	currentHash := func(p string) (string, error) {
		abs := destinations[p]
		hash, err := hashFile(abs)
		if errors.Is(err, os.ErrNotExist) {
			return "", nil
		}
		return hash, err
	}
	checkCurrent := func(p string) error {
		current, err := currentHash(p)
		if err != nil {
			return err
		}
		if current != hashes[p] {
			return fmt.Errorf("本机文件在同步期间已修改，已保留内容，请重试：%s", p)
		}
		return nil
	}
	apply := func() error {
		if err := checkReady(); err != nil {
			return err
		}
		// Check the entire batch before writing its first file, then recheck
		// each destination immediately before replacement.
		for _, p := range keys {
			v := combined[p]
			if v.Hash == hashes[p] && (v.Deleted == 0 || hashes[p] == "") {
				continue
			}
			if err := checkCurrent(p); err != nil {
				return err
			}
		}
		for _, p := range keys {
			if err := checkReady(); err != nil {
				return err
			}
			v := combined[p]
			abs := destinations[p]
			root := s.Roots.Library
			if strings.HasPrefix(p, "data/") {
				root = s.Roots.Data
			}
			if err := safeWorkingPath(abs, root); err != nil {
				return err
			}
			if (v.Deleted == 0 && v.Hash != hashes[p]) || (v.Deleted != 0 && hashes[p] != "") {
				if err := checkCurrent(p); err != nil {
					return err
				}
				if p == "data/"+assistantPrefsRelative {
					if err := s.Roots.preserveModelChoice(); err != nil {
						return err
					}
				}
				if hashes[p] != "" && (v.Deleted != 0 || len(v.Frontier) > 1) {
					trash := filepath.Join(s.Roots.Library, TrashDir, "folder-"+hashPrefix(hashes[p]), filepath.FromSlash(p))
					if err := safeWorkingPath(trash, s.Roots.Library); err != nil {
						return err
					}
					if err := copyAside(abs, trash); err != nil {
						return err
					}
				}
				// Persist invalidation before the first replacement in each
				// scope, even if the process exits before apply returns.
				incoming := arrived
				incoming.recordFile(p)
				if incoming != arrived && s.Changed != nil {
					s.savePendingRefresh(incoming, false)
				}
				if v.Deleted != 0 {
					if e = removeWorkingFile(abs); e != nil && !os.IsNotExist(e) {
						return e
					}
					result.Deleted++
				} else {
					src := staged[v.Hash]
					if e = writeFile(abs, time.UnixMilli(v.MTime), func(w *os.File) error {
						r, e := os.Open(src)
						if e != nil {
							return e
						}
						defer r.Close()
						_, e = io.Copy(w, r)
						return e
					}); e != nil {
						return e
					}
					result.Downloaded++
					result.Bytes += v.Size
				}
				arrived = incoming
			}
			next[p] = v
		}
		return nil
	}
	if s.ApplyFiles != nil {
		e = s.ApplyFiles(apply)
	} else {
		e = apply()
	}
	changed := arrived != (RefreshScope{})
	var failed RefreshScope
	if checkRoots() == nil {
		// Even a partial apply must refresh the index; cancellation must not hide
		// already installed files. The original error still reaches the caller.
		failed = s.refreshFiles(ctx, arrived, syncIndexTimeout)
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
	// Keep the previous marker active until all manifests,
	// paths and payloads have passed validation. Keep its stable library ID.
	if marker.Version < folderVersion {
		marker.Version = folderVersion
		upgraded, _ := json.Marshal(marker)
		if err := f.put(ctx, "library.json", bytes.NewReader(upgraded)); err != nil {
			return result, err
		}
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
	return result, nil
}

func exchangeMarker(ctx context.Context, f *folderStorage) (folderMarker, error) {
	b, e := f.get(ctx, "library.json")
	if os.IsNotExist(e) {
		id := make([]byte, 16)
		rand.Read(id)
		m := folderMarker{Format: folderFormat, Version: folderVersion, ID: hex.EncodeToString(id)}
		if _, dav := f.Transport.(*WebDAV); dav {
			legacy, err := f.get(ctx, "manifest.json")
			if err == nil {
				if _, err := legacyWebDAVFiles(legacy); err != nil {
					return m, err
				}
				sum := sha256.Sum256(legacy)
				m.LegacyManifest = hex.EncodeToString(sum[:])
				if err := f.put(ctx, "objects/"+m.LegacyManifest, bytes.NewReader(legacy)); err != nil {
					return m, err
				}
			} else if !os.IsNotExist(err) {
				return m, err
			}
		}
		b, _ = json.Marshal(m)
		e = f.create(ctx, "library.json", b)
		if e == nil || os.IsExist(e) {
			b, e = f.get(ctx, "library.json")
		}
	}
	if e != nil {
		return folderMarker{}, e
	}
	return decodeMarker(b)
}
