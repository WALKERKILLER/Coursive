// Canvas bundles contain only domain artifacts. Extraction is confined to an
// empty caller-owned staging root and verifies the exact declared file set.
package portable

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
)

const CanvasBundleLimit int64 = 1 << 30
const maxMembers = 8192

var ErrCanvasBundle = errors.New("invalid canvas bundle")

type BundleManifest struct {
	Schema string            `json:"schema"`
	Title  string            `json:"title"`
	Files  map[string]string `json:"sha256"`
}
type BundleWriter struct {
	zip      *zip.Writer
	manifest BundleManifest
	size     int64
}

func NewCanvasBundle(w io.Writer, title string) *BundleWriter {
	return &BundleWriter{zip: zip.NewWriter(w), manifest: BundleManifest{Schema: "coursive/canvas-bundle@1", Title: title, Files: map[string]string{}}}
}
func allowedMember(name string) bool {
	if !fs.ValidPath(name) || len(name) > 1000 || strings.ContainsAny(name, "\\:\x00") {
		return false
	}
	for _, part := range strings.Split(name, "/") {
		if strings.HasPrefix(part, ".") {
			return false
		}
	}
	if name == "document.json" || name == "memory.json" {
		return true
	}
	return strings.HasPrefix(name, "assets/") || strings.HasPrefix(name, "drafts/") && strings.HasSuffix(name, ".json") || strings.HasPrefix(name, "commits/") && strings.HasSuffix(name, ".json") || strings.HasPrefix(name, "conversations/") && strings.HasSuffix(name, ".json") || strings.HasPrefix(name, "attachments/")
}
func (b *BundleWriter) Add(name string, r io.Reader) error {
	if !allowedMember(name) || len(b.manifest.Files) >= maxMembers || b.manifest.Files[name] != "" {
		return ErrCanvasBundle
	}
	w, err := b.zip.Create(name)
	if err != nil {
		return err
	}
	hash := sha256.New()
	n, err := io.Copy(io.MultiWriter(w, hash), io.LimitReader(r, CanvasBundleLimit-b.size+1))
	if err != nil {
		return err
	}
	b.size += n
	if b.size > CanvasBundleLimit-(2<<20) {
		return ErrCanvasBundle
	}
	b.manifest.Files[name] = hex.EncodeToString(hash.Sum(nil))
	return nil
}
func (b *BundleWriter) Finish() error {
	if b.manifest.Files["document.json"] == "" || b.manifest.Files["memory.json"] == "" {
		return ErrCanvasBundle
	}
	w, err := b.zip.Create("manifest.json")
	if err != nil {
		return err
	}
	if err = json.NewEncoder(w).Encode(b.manifest); err != nil {
		return err
	}
	return b.zip.Close()
}

func ExtractCanvasBundle(dest *os.Root, src io.ReaderAt, size int64) (BundleManifest, error) {
	var m BundleManifest
	if size <= 0 || size > CanvasBundleLimit {
		return m, ErrCanvasBundle
	}
	z, err := zip.NewReader(src, size)
	if err != nil {
		return m, ErrCanvasBundle
	}
	if len(z.File) < 3 || len(z.File) > maxMembers+1 {
		return m, ErrCanvasBundle
	}
	seen := map[string]bool{}
	var total uint64
	for _, f := range z.File {
		if seen[f.Name] || !f.Mode().IsRegular() || f.Name != "manifest.json" && !allowedMember(f.Name) {
			return m, ErrCanvasBundle
		}
		seen[f.Name] = true
		if f.UncompressedSize64 > uint64(CanvasBundleLimit)-total {
			return m, ErrCanvasBundle
		}
		total += f.UncompressedSize64
		if f.Name == "manifest.json" {
			if f.UncompressedSize64 > 2<<20 {
				return m, ErrCanvasBundle
			}
			r, e := f.Open()
			if e != nil {
				return m, e
			}
			b, e := io.ReadAll(io.LimitReader(r, (2<<20)+1))
			r.Close()
			if e != nil || json.Unmarshal(b, &m) != nil {
				return m, ErrCanvasBundle
			}
		}
	}
	if m.Schema != "coursive/canvas-bundle@1" || strings.TrimSpace(m.Title) == "" || len(m.Title) > 512 || len(m.Files)+1 != len(z.File) || m.Files["document.json"] == "" || m.Files["memory.json"] == "" {
		return m, ErrCanvasBundle
	}
	for _, f := range z.File {
		if f.Name == "manifest.json" {
			continue
		}
		digest, ok := m.Files[f.Name]
		if !ok || len(digest) != 64 {
			return m, ErrCanvasBundle
		}
		if err = dest.MkdirAll(path.Dir(f.Name), 0700); err != nil {
			return m, err
		}
		target, err := dest.OpenFile(f.Name, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0600)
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
		err = errors.Join(err, target.Close(), r.Close())
		if err != nil {
			return m, err
		}
		if n != int64(f.UncompressedSize64) || hex.EncodeToString(hash.Sum(nil)) != digest {
			return m, fmt.Errorf("%w: checksum", ErrCanvasBundle)
		}
	}
	return m, nil
}
