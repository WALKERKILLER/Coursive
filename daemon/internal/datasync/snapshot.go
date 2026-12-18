package datasync

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strconv"

	"golang.org/x/text/unicode/norm"
)

// Admission captures the save generation and roots. Materializing a snapshot,
// including all file traversal and hashing, deliberately runs outside locks.
type roundSnapshot struct {
	dir    string
	files  map[string]File
	hashes map[string]string
}

func (s *roundSnapshot) close() { os.RemoveAll(s.dir) }

func (s *Service) snapshot(ctx context.Context, video *bool) (*roundSnapshot, error) {
	s.setProgress(&Progress{Step: "检查本地文件"})
	library, err := s.Roots.ScanLibrary(true)
	if err != nil {
		return nil, err
	}
	data, scanErr := s.Roots.ScanData()
	if scanErr != nil && !errors.Is(scanErr, errProfileUnavailable) {
		return nil, scanErr
	}
	dir, err := os.MkdirTemp(s.Roots.Data, ".snapshot-")
	if err != nil {
		return nil, err
	}
	snap := &roundSnapshot{dir, make(map[string]File), make(map[string]string)}
	ok := false
	defer func() {
		if !ok {
			snap.close()
		}
	}()
	all := append(library, data...)
	for i, f := range all {
		if i%50 == 0 {
			s.setProgress(&Progress{Step: "检查本地文件", Done: i, Total: len(all)})
		}
		if err = ctx.Err(); err != nil {
			return nil, err
		}
		f.Path = norm.NFC.String(f.Path)
		if !includeSyncFile(f.Path, video) {
			continue
		}
		if _, found := snap.files[f.Path]; found {
			return nil, fmt.Errorf("同步路径重名：%s", f.Path)
		}
		digest, err := snap.capture(ctx, &f, i)
		if err != nil {
			return nil, err
		}
		snap.files[f.Path] = f
		snap.hashes[f.Path] = digest
	}
	s.setProgress(&Progress{Step: "检查本地文件", Done: len(all), Total: len(all)})
	ok = true
	return snap, scanErr
}

// Mutable files may be atomically replaced between the probe and upload.
// Retain their bytes privately. Large immutable media is reverified at upload.
func (s *roundSnapshot) capture(ctx context.Context, f *File, i int) (string, error) {
	r, err := os.Open(f.Abs)
	if err != nil {
		return "", err
	}
	defer r.Close()
	fi, err := r.Stat()
	if err != nil {
		return "", err
	}
	if !sameRevision(f.revision, fi) {
		return "", fmt.Errorf("file changed while scanning %s", f.Path)
	}
	hash := sha256.New()
	var w io.Writer = hash
	if !IsMedia(f.Path) {
		dst := filepath.Join(s.dir, strconv.Itoa(i))
		out, err := os.OpenFile(dst, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0600)
		if err != nil {
			return "", err
		}
		defer out.Close()
		w = io.MultiWriter(hash, out)
		f.Abs = dst
	}
	n, err := io.Copy(w, &ctxReader{ctx, r})
	if err != nil {
		return "", err
	}
	after, err := r.Stat()
	if err != nil {
		return "", err
	}
	if n != f.Size || !sameRevision(fi, after) {
		return "", fmt.Errorf("file changed while reading %s", f.Path)
	}
	return hex.EncodeToString(hash.Sum(nil)), nil
}
func sameRevision(before, after os.FileInfo) bool {
	return before != nil && after != nil && os.SameFile(before, after) && before.Size() == after.Size() && before.ModTime().Equal(after.ModTime())
}
