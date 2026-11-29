package filecommit

import (
	"errors"
	"os"
	"path/filepath"
)

// MoveNew moves an entry within root to a vacant name. An existing destination
// is never replaced. The hard-link fallback applies to files and can leave both
// names pointing to the same file if unlink fails.
func MoveNew(root *os.Root, from, to string) error {
	from, to = filepath.FromSlash(from), filepath.FromSlash(to)
	if !filepath.IsLocal(from) || !filepath.IsLocal(to) ||
		from != filepath.Clean(from) || to != filepath.Clean(to) || from == "." || to == "." {
		return &os.LinkError{Op: "move", Old: from, New: to, Err: os.ErrInvalid}
	}
	err := renameExclusive(root, from, to)
	if errors.Is(err, errors.ErrUnsupported) {
		info, statErr := root.Lstat(from)
		if statErr != nil {
			return statErr
		}
		if !info.Mode().IsRegular() {
			return &os.LinkError{Op: "move", Old: from, New: to, Err: err}
		}
		if err := root.Link(from, to); err != nil {
			return err
		}
		return root.Remove(from)
	}
	if err != nil {
		return &os.LinkError{Op: "move", Old: from, New: to, Err: err}
	}
	return nil
}

func renameExclusive(root *os.Root, from, to string) error {
	source, err := root.Open(filepath.Dir(from))
	if err != nil {
		return err
	}
	defer source.Close()
	destination, err := root.Open(filepath.Dir(to))
	if err != nil {
		return err
	}
	defer destination.Close()
	return renameExclusiveAt(source, filepath.Base(from), destination, filepath.Base(to))
}
