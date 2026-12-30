package vault

import (
	"errors"
	"io"
	"io/fs"
	"os"
	"path/filepath"
	"runtime"
	"strings"
)

// ValidRelative accepts slash-separated paths supplied by a client or package.
// Check the original spelling before any operation that could discard a component.
func ValidRelative(rel string) bool {
	if strings.Contains(rel, "..") || !validLeaf(rel) {
		return false
	}
	return filepath.IsLocal(filepath.FromSlash(rel))
}

func ValidSegment(name string) bool {
	return !strings.Contains(name, "..") && !strings.ContainsAny(name, "/\\:\x00") &&
		name != "" && name != "." && filepath.Base(name) == name && filepath.IsLocal(name)
}

// ExternalPath validates a user selection before normalization. The selection
// itself can be outside the library. Descendants must use the retained root.
func ExternalPath(raw string) (string, error) {
	if raw == "" || strings.Contains(raw, "..") || strings.ContainsRune(raw, 0) {
		return "", fs.ErrInvalid
	}
	abs, err := filepath.Abs(filepath.Clean(raw))
	if err != nil {
		return "", err
	}
	if strings.Contains(abs, "..") || !filepath.IsAbs(abs) {
		return "", fs.ErrInvalid
	}
	return abs, nil
}

func OpenExternalRoot(raw string) (*os.Root, error) {
	return externalRoot(raw, false, 0)
}

// Start at the volume instead of following links in the selected directory's
// ancestors. macOS exposes its temporary directories through system aliases.
func externalRoot(raw string, create bool, mode fs.FileMode) (*os.Root, error) {
	abs, err := ExternalPath(raw)
	if err != nil {
		return nil, err
	}
	base := filepath.VolumeName(abs) + string(filepath.Separator)
	if runtime.GOOS == "darwin" {
		switch {
		case abs == "/var" || strings.HasPrefix(abs, "/var/"):
			base = "/var"
		case abs == "/tmp" || strings.HasPrefix(abs, "/tmp/"):
			base = "/tmp"
		}
	}
	if strings.Contains(base, "..") || !strings.HasPrefix(abs, base) {
		return nil, fs.ErrInvalid
	}
	root, err := os.OpenRoot(base)
	if err != nil || base == abs {
		return root, err
	}
	defer root.Close()
	rel := strings.TrimPrefix(filepath.ToSlash(strings.TrimPrefix(abs, base)), "/")
	if !ValidRelative(rel) {
		return nil, fs.ErrInvalid
	}
	return directory(root, rel, create, mode)
}

// RootPath gives overlap checks the canonical spelling of the system aliases
// accepted above. Keep the caller's spelling in Root.Name for exported paths.
func RootPath(root *os.Root) string {
	name := filepath.Clean(root.Name())
	if runtime.GOOS == "darwin" && (name == "/var" || name == "/tmp" ||
		strings.HasPrefix(name, "/var/") || strings.HasPrefix(name, "/tmp/")) {
		return "/private" + name
	}
	return name
}

// ExternalParent pins the containing directory of a single external entry.
// In particular a volume root cannot be treated as a removable leaf.
func ExternalParent(raw string) (*os.Root, string, error) {
	abs, err := ExternalPath(raw)
	if err != nil {
		return nil, "", err
	}
	dir, name := filepath.Dir(abs), filepath.Base(abs)
	if !ValidSegment(name) || !strings.HasPrefix(abs, dir) || filepath.Join(dir, name) != abs {
		return nil, "", fs.ErrInvalid
	}
	root, err := OpenExternalRoot(dir)
	return root, name, err
}

func OpenExternalFile(raw string) (*os.File, error) {
	dir, name, err := ExternalParent(raw)
	if err != nil {
		return nil, err
	}
	defer dir.Close()
	return OpenFile(dir, name)
}

func ReadExternalFile(raw string) ([]byte, error) {
	f, err := OpenExternalFile(raw)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	return io.ReadAll(f)
}

func PublishExternal(raw string, data []byte) error {
	dir, name, err := ExternalParent(raw)
	if err != nil {
		return err
	}
	defer dir.Close()
	return Publish(dir, name, data)
}

// Open each component independently so even an in-tree link cannot redirect
// writes to a sibling. Verify identity across the Lstat/OpenRoot pair.
func directory(root *os.Root, rel string, create bool, mode fs.FileMode) (*os.Root, error) {
	if !fs.ValidPath(rel) || strings.ContainsAny(rel, "\\:\x00") {
		return nil, fs.ErrInvalid
	}
	current, err := root.OpenRoot(".")
	if err != nil || rel == "." {
		return current, err
	}
	for _, component := range strings.Split(rel, "/") {
		info, e := current.Lstat(component)
		if create && errors.Is(e, fs.ErrNotExist) {
			if e = current.Mkdir(component, mode); e == nil || errors.Is(e, fs.ErrExist) {
				info, e = current.Lstat(component)
			}
		}
		if e == nil && !info.IsDir() {
			e = fs.ErrInvalid
		}
		if e != nil {
			current.Close()
			return nil, e
		}
		next, e := current.OpenRoot(component)
		current.Close()
		if e != nil {
			return nil, e
		}
		opened, e := next.Stat(".")
		if e != nil || !os.SameFile(info, opened) {
			next.Close()
			return nil, fs.ErrInvalid
		}
		current = next
	}
	return current, nil
}
