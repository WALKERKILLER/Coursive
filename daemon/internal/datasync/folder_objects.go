package datasync

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"io"
	"os"
)

func hashPrefix(hash string) string {
	if len(hash) >= 12 {
		return hash[:12]
	}
	return "unknown"
}

// Read at most one byte beyond the declared size before accepting a digest.
func copyVerified(ctx context.Context, dst io.Writer, src io.Reader, size int64, hash string) error {
	h := sha256.New()
	n, err := io.Copy(io.MultiWriter(dst, h), io.LimitReader(&ctxReader{ctx, src}, size+1))
	if err != nil {
		return err
	}
	if n != size || hex.EncodeToString(h.Sum(nil)) != hash {
		return errObjectMismatch
	}
	return nil
}

var errObjectMismatch = errors.New("文件大小或哈希校验失败")

func (s *Service) ensureObject(ctx context.Context, f *folderStorage, file File, h string, listed map[string]bool) (bool, error) {
	name := "objects/" + h
	var r io.ReadCloser
	var err error = os.ErrNotExist
	if listed == nil || listed[h] {
		r, err = f.open(uploadProbe(ctx), name)
	}
	if err == nil {
		err = copyVerified(ctx, io.Discard, r, file.Size, h)
		r.Close()
		if err == nil {
			return false, nil
		}
	}
	if !errors.Is(err, os.ErrNotExist) && !errors.Is(err, errObjectMismatch) {
		return false, err
	}
	src, err := os.Open(file.Abs)
	if err != nil {
		return false, err
	}
	defer src.Close()
	return true, s.publishVerified(ctx, f, src, file.Size, h)
}

// Verify an immutable snapshot before replacing an exchange object.
func (s *Service) publishVerified(ctx context.Context, f *folderStorage, src io.Reader, size int64, h string) error {
	tmp, err := os.CreateTemp(s.Roots.Data, "folder-publish-")
	if err != nil {
		return err
	}
	defer os.Remove(tmp.Name())
	defer tmp.Close()
	if err := copyVerified(ctx, tmp, src, size, h); err != nil {
		return err
	}
	if _, err := tmp.Seek(0, io.SeekStart); err != nil {
		return err
	}
	return f.put(ctx, "objects/"+h, tmp)
}
