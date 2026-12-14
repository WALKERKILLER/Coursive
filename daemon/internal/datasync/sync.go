package datasync

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"golang.org/x/text/unicode/norm"
	"io"
	"log/slog"
	"os"
	"path/filepath"
	"strings"
	"time"
)

type hashRec struct {
	Size  int64  `json:"size"`
	MTime int64  `json:"mtime_ns"`
	Hash  string `json:"sha256"`
}

func (s *Service) cachePath() string { return filepath.Join(s.Roots.Data, "sync-cache.json") }

func hashFile(p string) (string, error) {
	f, err := os.Open(p)
	if err != nil {
		return "", err
	}
	defer f.Close()
	h := sha256.New()
	if _, err := io.Copy(h, f); err != nil {
		return "", err
	}
	return hex.EncodeToString(h.Sum(nil)), nil
}

// localFiles lists this device's files with their hashes, reusing hashes of
// files whose size and time did not change.
func (s *Service) localFiles(ctx context.Context, media bool) (map[string]File, map[string]string, error) {
	return s.localFilesScoped(ctx, media, nil)
}

func (s *Service) localFilesScoped(ctx context.Context, media bool, accept func(File) bool) (map[string]File, map[string]string, error) {
	s.setProgress(&Progress{Step: "检查本地文件"})
	cache := map[string]hashRec{}
	if b, err := os.ReadFile(s.cachePath()); err == nil {
		json.Unmarshal(b, &cache)
	}
	files := map[string]File{}
	hashes := map[string]string{}
	next := map[string]hashRec{}
	library, err := s.Roots.ScanLibrary(media)
	if err != nil {
		return nil, nil, err
	}
	data, scanErr := s.Roots.ScanData()
	if scanErr != nil && !errors.Is(scanErr, errProfileUnavailable) {
		return nil, nil, scanErr
	}
	all := append(library, data...)
	for i, f := range all {
		if i%50 == 0 {
			s.setProgress(&Progress{Step: "检查本地文件", Done: i, Total: len(all)})
		}
		f.Path = norm.NFC.String(f.Path)
		if _, exists := files[f.Path]; exists {
			return nil, nil, fmt.Errorf("同步路径重名：%s", f.Path)
		}

		if accept != nil && !accept(f) {
			continue
		}
		if err := ctx.Err(); err != nil {
			return nil, nil, err
		}
		rec, ok := cache[f.Path]
		if !ok || rec.Size != f.Size || rec.MTime != f.ModTime.UnixNano() {
			h, err := hashFile(f.Abs)
			if err != nil {
				return nil, nil, err
			}
			rec = hashRec{Size: f.Size, MTime: f.ModTime.UnixNano(), Hash: h}
		}
		files[f.Path], hashes[f.Path], next[f.Path] = f, rec.Hash, rec
	}
	s.setProgress(&Progress{Step: "检查本地文件", Done: len(all), Total: len(all)})
	if b, err := json.Marshal(next); err == nil {
		writeFile(s.cachePath(), time.Time{}, func(f *os.File) error { _, err := f.Write(b); return err })
	}
	return files, hashes, scanErr
}

// Sync runs one round on the configured connection.
func (s *Service) Sync(ctx context.Context) (Result, error) {
	return s.sync(ctx, nil)
}

// admit, when supplied, checks automatic work under the transfer and settings locks.
func (s *Service) sync(ctx context.Context, admit func() bool) (Result, error) {
	if err := ctx.Err(); err != nil {
		return Result{}, err
	}
	if !s.runMu.TryLock() {
		return Result{}, ErrBusy
	}
	defer s.runMu.Unlock()
	s.mu.Lock()
	s.loadLocked()
	if admit != nil && (s.indexPausedLocked() || !admit()) {
		s.mu.Unlock()
		return Result{}, nil
	}
	if !s.cfg.configured() {
		s.mu.Unlock()
		return Result{}, ErrNotConfigured
	}
	checkRoots, rootErr := s.Roots.retainIdentity()
	if rootErr != nil {
		s.mu.Unlock()
		return Result{}, rootErr
	}
	if admit == nil && !s.cfg.FullLibrary {
		next := s.cfg
		next.FullLibrary = true
		if err := s.persistConfigLocked(next); err != nil {
			s.mu.Unlock()
			return Result{}, err
		}
		s.cfg = next
	}
	generation := s.saveGeneration
	s.running = true
	s.indexRemaining = syncIndexTimeout
	s.mu.Unlock()
	s.setProgress(&Progress{Step: "连接同步资料库"})
	res, err := s.transfer(ctx, admit != nil)
	res.At = time.Now().UnixMilli()
	if err != nil {
		res.Error = err.Error()
	}
	s.mu.Lock()
	s.running, s.progress = false, nil
	if s.pendingRefreshLocked() != (RefreshScope{}) {
		if s.indexPausedLocked() && res.Error == "" {
			res.Error = "资料库索引多次超时，已暂停自动同步。请手动同步以重试索引。"
		} else {
			res.Errors = append(res.Errors, "已接收的资料或会话尚未刷新，下一次同步会重试")
		}
		res.Partial = true
	}
	if err == nil && !res.Partial && generation == s.saveGeneration {
		s.cfg.PendingSave = false
		s.cancelPendingSyncLocked()
	}
	s.cfg.Last = &res
	// Do not recreate a private root that disappeared during the round.
	if checkRoots() == nil {
		s.saveLocked()
	}
	s.mu.Unlock()
	if err == nil && ctx.Err() == nil && !res.Partial && res.Error == "" && len(res.Errors) == 0 && res.ConflictDir == "" && checkRoots() == nil {
		s.mu.Lock()
		clean := generation == s.saveGeneration && !s.cfg.PendingSave
		s.mu.Unlock()
		if clean {
			if e := s.sweepAttachments(time.Now()); e != nil {
				slog.Warn("attachment collection deferred", "error", e)
			}
		}
	}
	s.publish("sync_done", res)
	return res, err
}

func keptPath(root, p string) string {
	return filepath.Join(root, filepath.FromSlash(strings.TrimPrefix(p, "library/")))
}

// Keep the normal status and gate cleanup path after an unexpected background failure.
func (s *Service) transfer(ctx context.Context, automatic bool) (res Result, err error) {
	if automatic {
		defer func() {
			if recover() != nil {
				res.Partial = true
				err = errors.New("自动同步意外中断，请检查同步目录后重试")
			}
		}()
	}
	return s.syncFolder(ctx)
}
