package datasync

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"io"
	"os"
	"path/filepath"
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

// An inventory belongs to exactly one transfer. A remote listing can
// suppress a miss. Only a rooted, previously verified version can prove a hit.
type objectInventory struct {
	listed   map[string]bool
	snapshot *roundSnapshot
	local    *LocalFolder
	cache    *folderCache
	stage    string
}

type countedReader struct {
	io.Reader
	n *int64
}

func (r countedReader) Read(p []byte) (int, error) {
	n, err := r.Reader.Read(p)
	*r.n += int64(n)
	return n, err
}

// Downloads always verify the bytes delivered to stage. An upload probe may
// reuse a receipt, but never infers integrity from a matching name or size.
func (o *objectInventory) verify(ctx context.Context, f *folderStorage, dst io.Writer, size int64, h string, probe bool) error {
	if err := ctx.Err(); err != nil {
		return err
	}
	name := "objects/" + h
	var before fileVersion
	if o.local != nil {
		var err error
		before, err = o.local.version(name)
		if err != nil {
			if o.cache != nil {
				delete(o.cache.Objects, h)
			}
			return err
		}
		if o.cache != nil {
			if probe && before.ID.Device == o.cache.Scope.Exchange.Device && before.reliable() && before.Size == size && before == o.cache.Objects[h] {
				return nil
			}
			delete(o.cache.Objects, h)
		}
	}
	r, err := f.open(ctx, name)
	if err != nil {
		return err
	}
	defer r.Close()
	// A parent directory could have been exchanged between Lstat and Open.
	if o.cache != nil && before.reliable() {
		opened, err := r.(*os.File).Stat()
		if err != nil {
			return err
		}
		if !opened.Mode().IsRegular() || versionOf(o.local.root, filepath.FromSlash(name), opened) != before {
			return errObjectMismatch
		}
	}
	var src io.Reader = r
	if o.snapshot != nil && o.snapshot.stats != nil {
		src = countedReader{r, &o.snapshot.stats.objectBytes}
	}
	if err = copyVerified(ctx, dst, src, size, h); err != nil {
		return err
	}
	if o.cache != nil && before.reliable() {
		after, err := o.local.version(name)
		if err != nil {
			return err
		}
		if before != after || after.Size != size {
			return errObjectMismatch
		}
		if after.ID.Device == o.cache.Scope.Exchange.Device {
			o.cache.Objects[h] = after
		}
	}
	return nil
}

func (s *Service) ensureObject(ctx context.Context, f *folderStorage, file File, h string, o *objectInventory) (bool, error) {
	if o == nil {
		lease, err := newTransferLease(s.Roots.Data, stagePrefix)
		if err != nil {
			return false, err
		}
		defer lease.close()
		o = &objectInventory{stage: filepath.Join(s.Roots.Data, lease.name)}
	}
	if o.listed == nil || o.listed[h] {
		err := o.verify(uploadProbe(ctx), f, io.Discard, file.Size, h, true)
		if err == nil {
			return false, nil
		}
		if !errors.Is(err, os.ErrNotExist) && !errors.Is(err, errObjectMismatch) {
			return false, err
		}
	}
	if err := o.publishVerified(ctx, f, file, h); err != nil {
		return false, err
	}
	// The atomic publisher closes before rename. Re-read just this new object
	// to bind a receipt to the bytes at its final name, even with other writers.
	if o.cache != nil {
		if err := o.verify(ctx, f, io.Discard, file.Size, h, false); err != nil {
			return false, err
		}
	}
	return true, nil
}

// Stage and verify before publication, including for media and uncopied
// cache hits. A late editor can invalidate the source but cannot change tmp.
func (o *objectInventory) publishVerified(ctx context.Context, f *folderStorage, file File, h string) error {
	snap := o.snapshot
	var v fileVersion
	var lazy bool
	if snap != nil {
		v, lazy = snap.lazy[file.Path]
	}
	src, err := os.Open(file.Abs)
	if err != nil {
		return err
	}
	defer src.Close()
	if lazy {
		pinned, e := src.Stat()
		if e != nil {
			return e
		}
		if !sameRevision(file.revision, pinned) || !matchesVersion(file.Abs, pinned, v) {
			return errObjectMismatch
		}
	}
	tmp, err := os.CreateTemp(o.stage, publishPrefix)
	if err != nil {
		return err
	}
	defer os.Remove(tmp.Name())
	defer tmp.Close()
	var input io.Reader = src
	if lazy && snap.stats != nil {
		input = countedReader{src, &snap.stats.localBytes}
	}
	if err := copyVerified(ctx, tmp, input, file.Size, h); err != nil {
		return err
	}
	if lazy && !matchesVersion(file.Abs, file.revision, v) {
		return errObjectMismatch
	}
	if _, err := tmp.Seek(0, io.SeekStart); err != nil {
		return err
	}
	return f.put(ctx, "objects/"+h, tmp)
}
