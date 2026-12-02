//go:build unix

package datasync

import (
	"os"

	"golang.org/x/sys/unix"
)

func removeEmptyDirectoryAt(parent *os.File, name string) {
	// AT_REMOVEDIR cannot unlink a regular file or a symlink swapped into place.
	_ = unix.Unlinkat(int(parent.Fd()), name, unix.AT_REMOVEDIR)
}
