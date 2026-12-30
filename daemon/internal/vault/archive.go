package vault

import (
	"archive/tar"
	"archive/zip"
	"bufio"
	"bytes"
	"errors"
	"fmt"
	"io"
	"math"
	"os"
	"path"
	"path/filepath"
	"runtime"
	"strings"
)

// ExtractOptions applies to one archive. Only verified system bundles may
// opt into links. ZIP entries are always limited to files and directories.
type ExtractOptions struct {
	StripComponents       int
	Filter                func(rel string) bool
	MaxFileBytes          int64
	MaxTotalBytes         int64
	MaxEntries            int
	Overwrite             bool
	AllowRelativeSymlinks bool
	AllowGuestSymlinks    bool // a root file system: absolute targets are resolved inside it
	CopyHardlinks         bool
	IgnoreSpecialFiles    bool
	Private               bool // owner-only permissions for plugin staging
}

var ErrArchiveSize = errors.New("解包后超过大小限制")

type extractor struct {
	ExtractOptions
	root      *os.Root
	destAbs   string
	dirMode   os.FileMode
	remaining int64
}

func openExtractor(dest string, opts ExtractOptions) (*extractor, error) {
	if opts.MaxFileBytes <= 0 {
		opts.MaxFileBytes = 512 << 20
	}
	if opts.MaxTotalBytes <= 0 {
		opts.MaxTotalBytes = 2 << 30
	}
	if opts.MaxEntries <= 0 {
		opts.MaxEntries = 100_000
	}
	perm := os.FileMode(0o755)
	if opts.Private {
		perm = 0o700
	}
	destAbs, err := filepath.Abs(dest)
	if err != nil {
		return nil, err
	}
	if err := os.MkdirAll(filepath.Clean(dest), perm); err != nil {
		return nil, err
	}
	root, err := os.OpenRoot(dest)
	if err != nil {
		return nil, err
	}
	return &extractor{opts, root, destAbs, perm, opts.MaxTotalBytes}, nil
}

// ArchivePath checks the original name before cleaning or stripping release
// folders. Reject Windows paths even when extracting on Unix.
func ArchivePath(name string, strip int) (string, error) {
	if name == "" || strings.ContainsAny(name, "\x00\\") || strings.HasPrefix(name, "/") ||
		filepath.VolumeName(name) != "" {
		return "", fmt.Errorf("路径 %q 越出解包目录", name)
	}
	for part := range strings.SplitSeq(name, "/") {
		if part == ".." || len(part) >= 2 && part[1] == ':' {
			return "", fmt.Errorf("路径 %q 越出解包目录", name)
		}
	}
	rel := path.Clean(name)
	for range strip {
		_, rest, ok := strings.Cut(rel, "/")
		if !ok {
			return "", nil
		}
		rel = rest
	}
	if rel == "." {
		return "", nil
	}
	if !filepath.IsLocal(filepath.FromSlash(rel)) {
		return "", fmt.Errorf("路径 %q 越出解包目录", name)
	}
	return rel, nil
}

func (x *extractor) entry(name string) (string, error) {
	if x.MaxEntries == 0 {
		return "", errors.New("压缩包条目过多")
	}
	x.MaxEntries--
	rel, err := ArchivePath(name, x.StripComponents)
	if err != nil || rel == "" || x.Filter != nil && !x.Filter(rel) {
		return "", err
	}
	return rel, nil
}

// Check each existing ancestor before creating any missing directories.
// Root also enforces containment if a directory changes during extraction.
func (x *extractor) noSymlinkParents(rel string) error {
	dir := ""
	for part := range strings.SplitSeq(path.Dir(rel), "/") {
		dir = path.Join(dir, part)
		fi, err := x.root.Lstat(filepath.FromSlash(dir))
		if errors.Is(err, os.ErrNotExist) {
			return nil
		}
		if err != nil {
			return err
		}
		if fi.Mode()&os.ModeSymlink != 0 || !fi.IsDir() {
			return fmt.Errorf("解包路径包含链接或非目录 %q", dir)
		}
	}
	return nil
}

func (x *extractor) directory(rel string, mode os.FileMode) error {
	if err := x.noSymlinkParents(rel); err != nil {
		return err
	}
	name := filepath.FromSlash(rel)
	if fi, err := x.root.Lstat(name); err == nil && !fi.IsDir() {
		return fmt.Errorf("解包目录已被占用 %q", rel)
	} else if err != nil && !errors.Is(err, os.ErrNotExist) {
		return err
	}
	if err := x.root.MkdirAll(name, x.dirMode); err != nil {
		return err
	}
	if x.Overwrite {
		return chmodDirectory(x.root, name, mode.Perm()|0o700)
	}
	return nil
}

// chmodDirectory avoids (*os.Root).Chmod on Unix: Go's Linux implementation
// invokes fchmodat2 (Linux 6.6, syscall 452), which Android's Zygote seccomp
// filter terminates with SIGSYS instead of returning ENOSYS.
func chmodDirectory(root *os.Root, name string, perm os.FileMode) error {
	if runtime.GOOS == "windows" {
		return root.Chmod(name, perm)
	}
	linfo, err := root.Lstat(name)
	if err != nil {
		return err
	}
	if !linfo.IsDir() {
		return fmt.Errorf("解包目录已被占用 %q", name)
	}
	d, err := root.Open(name)
	if err != nil {
		return err
	}
	opened, err := d.Stat()
	if err == nil && !os.SameFile(linfo, opened) {
		err = fmt.Errorf("解包目录已被替换 %q", name)
	}
	if err == nil {
		err = d.Chmod(perm)
	}
	return errors.Join(err, d.Close())
}

func (x *extractor) prepare(rel string) error {
	if err := x.noSymlinkParents(rel); err != nil {
		return err
	}
	if err := x.root.MkdirAll(filepath.FromSlash(path.Dir(rel)), x.dirMode); err != nil {
		return err
	}
	if x.Overwrite {
		if err := x.root.Remove(filepath.FromSlash(rel)); err != nil && !errors.Is(err, os.ErrNotExist) {
			return err
		}
	}
	return nil
}

func (x *extractor) file(rel string, mode os.FileMode, size int64, r io.Reader) error {
	limit := min(x.MaxFileBytes, x.remaining, math.MaxInt64-1)
	if size < 0 || size > limit {
		return ErrArchiveSize
	}
	if err := x.prepare(rel); err != nil {
		return err
	}
	perm := mode.Perm() | 0o600
	if x.Private {
		perm = 0o600
		if mode&0o111 != 0 {
			perm = 0o700
		}
	}
	name := filepath.FromSlash(rel)
	f, err := x.root.OpenFile(name, os.O_CREATE|os.O_WRONLY|os.O_EXCL, perm)
	if err != nil {
		return err
	}
	n, err := io.Copy(f, io.LimitReader(r, limit+1))
	if err == nil && n <= limit && n == size && x.Overwrite {
		err = f.Chmod(perm)
	}
	closeErr := f.Close()
	switch {
	case n > limit:
		err = ErrArchiveSize
	case err == nil && n != size:
		err = errors.New("压缩包条目大小不符")
	case err == nil:
		err = closeErr
	}
	if err != nil {
		x.root.Remove(name)
		return err
	}
	x.remaining -= n
	return nil
}

func (x *extractor) symlink(rel, link string) error {
	if x.AllowGuestSymlinks {
		// The guest resolves its own links. Extraction never follows one, so
		// a target outside dest cannot receive a later entry.
		if link == "" || strings.ContainsRune(link, 0) {
			return fmt.Errorf("非法链接目标 %q", link)
		}
		if err := x.prepare(rel); err != nil {
			return err
		}
		return x.root.Symlink(link, filepath.FromSlash(rel))
	}
	if link == "" || strings.ContainsAny(link, "\x00\\:") || strings.HasPrefix(link, "/") ||
		filepath.IsAbs(link) || filepath.VolumeName(link) != "" {
		return fmt.Errorf("非法链接目标 %q", link)
	}
	// A parent step after a named component could traverse a second link
	// before backing up. Leading parent steps (e.g. bin/npm -> ../lib/...) are safe.
	named := false
	for part := range strings.SplitSeq(link, "/") {
		switch part {
		case "", ".":
		case "..":
			if named {
				return fmt.Errorf("链接越界 %q", link)
			}
		default:
			named = true
		}
	}
	destAbs := x.destAbs
	resolved := filepath.Clean(filepath.Join(destAbs, filepath.Dir(filepath.FromSlash(rel)), filepath.FromSlash(link)))
	if resolved == destAbs || !strings.HasPrefix(resolved, destAbs+string(os.PathSeparator)) {
		return fmt.Errorf("链接越界 %q", link)
	}
	if err := x.prepare(rel); err != nil {
		return err
	}
	return x.root.Symlink(filepath.FromSlash(link), filepath.FromSlash(rel))
}

func (x *extractor) copyHardlink(rel, target string) error {
	if err := x.noSymlinkParents(target); err != nil {
		return err
	}
	name := filepath.FromSlash(target)
	fi, err := x.root.Lstat(name)
	if err != nil {
		return err
	}
	if !fi.Mode().IsRegular() {
		return fmt.Errorf("硬链接目标不是普通文件 %q", target)
	}
	f, err := x.root.Open(name)
	if err != nil {
		return err
	}
	defer f.Close()
	return x.file(rel, fi.Mode(), fi.Size(), f)
}

// ExtractTar extracts an uncompressed tar stream. Hard links are copied
// last so their targets may appear later in the archive.
func ExtractTar(r io.Reader, dest string, opts ExtractOptions) error {
	x, err := openExtractor(dest, opts)
	if err != nil {
		return err
	}
	defer x.root.Close()
	type hardlink struct{ rel, target string }
	var links []hardlink
	br := bufio.NewReader(r)
	tr := tar.NewReader(br)
	for {
		h, err := tr.Next()
		if err == io.EOF {
			break
		}
		if err != nil {
			return err
		}
		rel, err := x.entry(h.Name)
		if err != nil {
			return err
		}
		if h.Size < 0 || h.Size > min(x.MaxFileBytes, x.remaining) {
			return ErrArchiveSize
		}
		switch h.Typeflag {
		case tar.TypeDir:
			if rel != "" {
				err = x.directory(rel, h.FileInfo().Mode())
			}
		case tar.TypeReg:
			if rel == "" {
				// Next still consumes the body of a filtered entry.
				x.remaining -= h.Size
				continue
			}
			err = x.file(rel, h.FileInfo().Mode(), h.Size, tr)
			// tar.Reader exposes exactly Size bytes, then silently skips the
			// rest of the block. Refuse data hidden in that padding.
			if pad := (-h.Size) & 511; err == nil && pad != 0 && h.PAXRecords["GNU.sparse.major"] == "" {
				padding, peekErr := br.Peek(int(pad))
				if peekErr != nil || len(bytes.Trim(padding, "\x00")) != 0 {
					x.root.Remove(filepath.FromSlash(rel))
					return tar.ErrHeader
				}
			}
		case tar.TypeSymlink:
			if !opts.AllowRelativeSymlinks && !opts.AllowGuestSymlinks {
				return fmt.Errorf("不允许符号链接 %q", h.Name)
			}
			if rel != "" {
				err = x.symlink(rel, h.Linkname)
			}
		case tar.TypeLink:
			if !opts.CopyHardlinks {
				return fmt.Errorf("不允许硬链接 %q", h.Name)
			}
			target, e := ArchivePath(h.Linkname, opts.StripComponents)
			if e != nil || target == "" {
				return fmt.Errorf("非法硬链接目标 %q", h.Linkname)
			}
			if rel != "" {
				links = append(links, hardlink{rel, target})
			}
		default:
			if !opts.IgnoreSpecialFiles {
				return fmt.Errorf("不允许特殊文件 %q", h.Name)
			}
			x.remaining -= h.Size
		}
		if err != nil {
			return err
		}
	}
	for _, l := range links {
		if err := x.copyHardlink(l.rel, l.target); err != nil {
			return fmt.Errorf("硬链接 %q: %w", l.rel, err)
		}
	}
	return nil
}

// ExtractZip never accepts symlinks, including in verified system archives.
func ExtractZip(zr *zip.Reader, dest string, opts ExtractOptions) error {
	x, err := openExtractor(dest, opts)
	if err != nil {
		return err
	}
	defer x.root.Close()
	for _, z := range zr.File {
		mode := z.Mode()
		if mode&os.ModeSymlink != 0 || !mode.IsRegular() && !mode.IsDir() {
			return fmt.Errorf("不允许链接或特殊文件 %q", z.Name)
		}
		rel, err := x.entry(z.Name)
		if err != nil {
			return err
		}
		if rel == "" {
			continue
		}
		if mode.IsDir() {
			if err := x.directory(rel, mode); err != nil {
				return err
			}
			continue
		}
		rc, err := z.Open()
		if err != nil {
			return err
		}
		err = x.file(rel, mode, int64(z.UncompressedSize64), rc)
		if closeErr := rc.Close(); err == nil {
			err = closeErr
		}
		if err != nil {
			return err
		}
	}
	return nil
}
