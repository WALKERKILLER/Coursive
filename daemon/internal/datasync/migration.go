package datasync

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"golang.org/x/text/unicode/norm"
	"os"
	"path/filepath"
	"strings"
)

// The v2 scope was incomplete. Only published, live entries contribute to the
// initial union. Their causal identities survive subsequent upgrade rounds.
func (s *Service) migrateManifest(ctx context.Context, storage *folderStorage, m *folderManifest) error {
	next := map[string]folderEntry{}
	for old, e := range m.Files {
		if e.Deleted != 0 {
			continue
		}
		p := old
		if strings.HasPrefix(old, "course-data/") {
			abs, ok := s.folderAbs(old)
			if !ok {
				return fmt.Errorf("旧同步路径无效：%s", old)
			}
			if strings.HasSuffix(old, "/metadata.json") {
				if len(e.Hash) != 64 {
					return errors.New("旧会话索引哈希无效")
				}
				if _, err := hex.DecodeString(e.Hash); err != nil {
					return err
				}
				data, err := storage.get(ctx, "objects/"+e.Hash)
				if err != nil {
					return err
				}
				sum := sha256.Sum256(data)
				if hex.EncodeToString(sum[:]) != e.Hash || int64(len(data)) != e.Size {
					return errors.New("旧会话索引校验失败")
				}
				course := strings.Split(old, "/")[1]
				if _, err := mergeFolderSessionMetadata([][]byte{data}, course); err != nil {
					return err
				}
				p = "data/agent/sessions-meta.json"
				// Each old course index describes an independent subset.
				e.Clock = map[string]uint64{"legacy-" + m.Device + "-" + courseHash(course): 1}
			} else {
				root, prefix := s.Roots.Library, "library/"
				if folderPrivateData(old) {
					root, prefix = s.Roots.Data, "data/"
				}
				rel, err := filepath.Rel(root, abs)
				if err != nil {
					return err
				}
				p = prefix + filepath.ToSlash(rel)
			}
		}
		p = norm.NFC.String(p)
		next[p] = combine(next[p], e)
	}
	m.Files = next
	return nil
}

// Previously observed files retain their clock when edited offline across the
// upgrade. Missing local files are deliberately left out of the new baseline.
func (s *Service) importLegacyBaseline(ctx context.Context, storage *folderStorage, id string, local map[string]File, dest map[string]folderEntry) error {
	p := filepath.Join(s.Roots.Data, "folder-base-"+id+".json")
	raw, err := os.ReadFile(p)
	if os.IsNotExist(err) {
		return nil
	}
	if err != nil {
		return err
	}
	var old folderBase
	if json.Unmarshal(raw, &old) != nil || old.Library != id || old.Files == nil {
		return fmt.Errorf("旧同步记录无效：%s", p)
	}
	m := folderManifest{Files: old.Files, Device: s.DeviceID()}
	if err := s.migrateManifest(ctx, storage, &m); err != nil {
		return err
	}
	for path, v := range m.Files {
		if _, ok := local[path]; ok && len(v.Frontier) == 0 {
			// A course-sized index is a subset, not a full-file baseline.
			if path != "data/agent/sessions-meta.json" {
				dest[path] = v
			}
		}
	}
	return nil
}

// The marker pins the single-writer inventory at the time of upgrade. Adopt
// each live path once. Opted-out video remains available on a later opt-in.
func (s *Service) adoptWebDAV(ctx context.Context, f *folderStorage, digest string, enabled func(string) bool, combined map[string]folderEntry, hashes map[string]string, unavailable map[string]error) error {
	if decoded, err := hex.DecodeString(digest); err != nil || len(decoded) != sha256.Size {
		return errors.New("旧 WebDAV 清单指纹无效")
	}
	data, err := f.get(ctx, "objects/"+digest)
	if err != nil {
		return err
	}
	sum := sha256.Sum256(data)
	if hex.EncodeToString(sum[:]) != digest {
		return errors.New("旧 WebDAV 清单指纹不匹配")
	}
	files, err := legacyWebDAVFiles(data)
	if err != nil {
		return err
	}
	live := map[string]folderEntry{}
	for p, entry := range files {
		if entry.Deleted != 0 || !enabled(p) {
			continue
		}
		if _, ok := s.Roots.Abs(p); !ok {
			// The old client's inventory can name files the current scope no
			// longer carries (a partial download's .part.json, device-only
			// settings). They cannot enter the new exchange, and one leftover
			// must not stall the whole upgrade.
			if portablePath(norm.NFC.String(p)) {
				continue
			}
			return fmt.Errorf("旧 WebDAV 路径无效：%s", p)
		}
		if _, ok := combined[p]; ok {
			continue
		}
		live[p] = folderEntry{Entry: entry, Clock: map[string]uint64{"legacy-webdav": 1}}
	}
	if err := validateFolderTransfer(live, nil); err != nil {
		return err
	}
	for p, v := range live {
		combined[p] = v
		if hashes[p] == v.Hash {
			continue
		}
		src, err := f.open(ctx, "files/"+p)
		if err == nil {
			err = s.publishVerified(ctx, f, src, v.Size, v.Hash)
			src.Close()
		}
		if err != nil {
			unavailable[p] = fmt.Errorf("%s (%s): %w", p, hashPrefix(v.Hash), err)
		}
	}
	return nil
}

func legacyWebDAVFiles(data []byte) (map[string]Entry, error) {
	var manifest struct {
		Format  string
		Version int
		Files   map[string]Entry
	}
	if json.Unmarshal(data, &manifest) != nil || manifest.Format != "coursive-sync" || manifest.Version != 1 || manifest.Files == nil {
		return nil, errors.New("旧 WebDAV 清单无效，已保留远端文件")
	}
	return manifest.Files, nil
}
