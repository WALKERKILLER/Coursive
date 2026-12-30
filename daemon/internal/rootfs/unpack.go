// Package rootfs unpacks the Linux root filesystem the Android app runs
// daemon in. Contract: docs/specs/draft-android-app.md
package rootfs

import (
	"compress/gzip"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"io"
	"strings"

	"github.com/walkerkiller/coursive/daemon/internal/vault"
)

// ErrChecksum means the archive is not the one asked for.
var ErrChecksum = errors.New("checksum mismatch")

type counter struct {
	r    io.Reader
	n    int64
	tick func(int64)
}

func (c *counter) Read(p []byte) (int, error) {
	n, err := c.r.Read(p)
	c.n += int64(n)
	if c.tick != nil {
		c.tick(c.n)
	}
	return n, err
}

// Unpack extracts a .tar.gz into dir, keeping modes and symlinks. Hard
// links become copies: Android does not let apps create them. Nothing is
// written through a symlink, so entries cannot escape dir. With want set,
// the archive's SHA-256 must match it; progress gets compressed bytes read.
func Unpack(r io.Reader, dir, want string, progress func(int64)) error {
	h := sha256.New()
	cr := &counter{r: io.TeeReader(r, h), tick: progress}
	gz, err := gzip.NewReader(cr)
	if err != nil {
		return err
	}
	defer gz.Close()
	if err := vault.ExtractTar(gz, dir, vault.ExtractOptions{
		Overwrite: true, AllowRelativeSymlinks: true, CopyHardlinks: true, IgnoreSpecialFiles: true,
	}); err != nil {
		return err
	}
	if _, err := io.Copy(io.Discard, cr); err != nil { // the checksum covers the whole file
		return err
	}
	if want != "" && !strings.EqualFold(hex.EncodeToString(h.Sum(nil)), want) {
		return ErrChecksum
	}
	return nil
}
