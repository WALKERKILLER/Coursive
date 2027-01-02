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
	err := MoveNewBetween(root, from, root, to)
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
	return err
}

// MoveFree publishes a file on volumes that may lack an exclusive rename and
// hard links, such as memory cards. There it checks the name and then renames,
// so it suits only a folder where Coursive reserved a free name.
func MoveFree(root *os.Root, from, to string) error {
	err := MoveNewBetween(root, from, root, to)
	if err == nil || errors.Is(err, os.ErrExist) {
		return err
	}
	if _, stat := root.Lstat(to); !errors.Is(stat, os.ErrNotExist) {
		return err
	}
	return root.Rename(from, to)
}

// MoveNewBetween renames an entry between retained roots without replacing
// a competing destination. Cross-device callers own their copy fallback.
func MoveNewBetween(source *os.Root, from string, destination *os.Root, to string) error {
	from, to = filepath.FromSlash(from), filepath.FromSlash(to)
	if !validRelativeName(from) || !validRelativeName(to) {
		return &os.LinkError{Op: "move", Old: from, New: to, Err: os.ErrInvalid}
	}
	err := renameBetween(source, from, destination, to)
	if err != nil {
		return &os.LinkError{Op: "move", Old: from, New: to, Err: err}
	}
	return nil
}

func validRelativeName(name string) bool {
	return filepath.IsLocal(name) && name == filepath.Clean(name) && name != "."
}

func renameBetween(sourceRoot *os.Root, from string, destinationRoot *os.Root, to string) error {
	source, err := sourceRoot.Open(filepath.Dir(from))
	if err != nil {
		return err
	}
	defer source.Close()
	destination, err := destinationRoot.Open(filepath.Dir(to))
	if err != nil {
		return err
	}
	defer destination.Close()
	return renameExclusiveAt(source, filepath.Base(from), destination, filepath.Base(to))
}
