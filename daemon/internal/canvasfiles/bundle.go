package canvasfiles

import (
	"archive/zip"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"os"
	"path"
	"strings"

	"github.com/walkerkiller/coursive/daemon/internal/vault"
)

// What a bundle carries: the notes, a private copy with its files, or a copy
// that also works without the original media.
const (
	ShareResults   = "share"
	PrivateCopy    = "private"
	OfflineArchive = "archive"

	BundleLimit      int64 = 10 << 30
	bundleSchema           = "coursive/canvas-bundle@1"
	maxBundleMembers       = 8192
)

var errBundle = errors.New("无效的画布包")

// BundleManifest declares the exact file set of a .coursive package: a zip of
// a canvas document, its copied files and conversations, with SHA-256 digests.
type BundleManifest struct {
	Schema string            `json:"schema"`
	Mode   string            `json:"mode,omitempty"`
	Title  string            `json:"title"`
	Files  map[string]string `json:"sha256"`
}

// Member names are fixed by kind; memory, drafts and commits are reserved for
// packages that carry them and are ignored by readers that do not.
func bundleMember(name string) bool {
	if !fs.ValidPath(name) || len(name) > 1000 || strings.ContainsAny(name, "\\:\x00") {
		return false
	}
	for _, part := range strings.Split(name, "/") {
		if strings.HasPrefix(part, ".") {
			return false
		}
	}
	switch {
	case name == "document.json", name == "memory.json":
		return true
	case strings.HasPrefix(name, "assets/"):
		return true
	}
	for _, dir := range []string{"conversations/", "drafts/", "commits/"} {
		if rest, ok := strings.CutPrefix(name, dir); ok && !strings.Contains(rest, "/") && strings.HasSuffix(rest, ".json") {
			return true
		}
	}
	return false
}

type BundleWriter struct {
	zip      *zip.Writer
	manifest BundleManifest
	size     int64
}

func NewBundleWriter(w io.Writer, title, mode string) *BundleWriter {
	return &BundleWriter{zip: zip.NewWriter(w), manifest: BundleManifest{Schema: bundleSchema, Mode: mode, Title: title, Files: map[string]string{}}}
}

func (b *BundleWriter) member(name string) (io.Writer, error) {
	return b.zip.CreateHeader(&zip.FileHeader{Name: name, Method: zip.Deflate})
}

func (b *BundleWriter) Add(name string, r io.Reader) error {
	if !bundleMember(name) || len(b.manifest.Files) >= maxBundleMembers || b.manifest.Files[name] != "" {
		return fmt.Errorf("%w：%s", errBundle, name)
	}
	w, err := b.member(name)
	if err != nil {
		return err
	}
	hash := sha256.New()
	n, err := io.Copy(io.MultiWriter(w, hash), io.LimitReader(r, BundleLimit-b.size+1))
	if err != nil {
		return err
	}
	b.size += n
	if b.size > BundleLimit-(2<<20) {
		return fmt.Errorf("%w：超过 10 GiB", errBundle)
	}
	b.manifest.Files[name] = hex.EncodeToString(hash.Sum(nil))
	return nil
}

func (m BundleManifest) validScope() bool {
	switch m.Mode {
	case ShareResults:
		return len(m.Files) == 1 && m.Files["document.json"] != ""
	case PrivateCopy, OfflineArchive:
		return true
	}
	return false
}

func (b *BundleWriter) Finish() error {
	if !b.manifest.validScope() || b.manifest.Files["document.json"] == "" {
		return errBundle
	}
	w, err := b.member("manifest.json")
	if err != nil {
		return err
	}
	raw, err := json.Marshal(b.manifest)
	if err != nil {
		return err
	}
	if len(raw) > 2<<20 {
		return errBundle
	}
	if _, err = w.Write(raw); err != nil {
		return err
	}
	return b.zip.Close()
}

// ExtractBundle writes every declared member into dest, which must be empty, and
// verifies each digest.
func ExtractBundle(dest *os.Root, src io.ReaderAt, size int64) (BundleManifest, error) {
	var m BundleManifest
	if size <= 0 || size > BundleLimit {
		return m, errBundle
	}
	z, err := zip.NewReader(src, size)
	if err != nil {
		return m, errBundle
	}
	if len(z.File) < 2 || len(z.File) > maxBundleMembers+1 {
		return m, errBundle
	}
	seen := map[string]bool{}
	var total uint64
	for _, f := range z.File {
		if seen[f.Name] || !f.Mode().IsRegular() || f.Name != "manifest.json" && !bundleMember(f.Name) {
			return m, errBundle
		}
		seen[f.Name] = true
		if f.UncompressedSize64 > uint64(BundleLimit)-total {
			return m, errBundle
		}
		total += f.UncompressedSize64
		if f.Name == "manifest.json" {
			if f.UncompressedSize64 > 2<<20 {
				return m, errBundle
			}
			r, err := f.Open()
			if err != nil {
				return m, err
			}
			b, err := io.ReadAll(io.LimitReader(r, (2<<20)+1))
			r.Close()
			if err != nil || json.Unmarshal(b, &m) != nil {
				return m, errBundle
			}
		}
	}
	// Legacy v1 manifests did not record the scope. Never guess it from
	// the presence or absence of a video file.
	if m.Mode != "" && !m.validScope() {
		return m, errBundle
	}
	if m.Schema != bundleSchema || strings.TrimSpace(m.Title) == "" || len(m.Title) > 512 || len(m.Files)+1 != len(z.File) || m.Files["document.json"] == "" {
		return m, errBundle
	}
	for _, f := range z.File {
		if f.Name == "manifest.json" {
			continue
		}
		digest, ok := m.Files[f.Name]
		if !ok || len(digest) != 64 {
			return m, errBundle
		}
		if err = vault.At(dest).MkdirAll(path.Dir(f.Name), 0o700); err != nil {
			return m, err
		}
		target, err := vault.At(dest).OpenFile(f.Name, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0o600)
		if err != nil {
			return m, err
		}
		r, err := f.Open()
		if err != nil {
			target.Close()
			return m, err
		}
		hash := sha256.New()
		n, err := io.Copy(io.MultiWriter(target, hash), io.LimitReader(r, int64(f.UncompressedSize64)+1))
		if err = errors.Join(err, target.Close(), r.Close()); err != nil {
			return m, err
		}
		if n != int64(f.UncompressedSize64) || hex.EncodeToString(hash.Sum(nil)) != digest {
			return m, fmt.Errorf("%w：校验失败", errBundle)
		}
	}
	return m, nil
}
