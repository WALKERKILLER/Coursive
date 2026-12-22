//go:build !windows

package datasync

import (
	"os"

	"golang.org/x/sys/unix"
)

// The inode change timestamp cannot be restored with Chtimes.
func changeTime(name string, _ os.FileInfo) (int64, error) {
	var st unix.Stat_t
	if err := unix.Lstat(name, &st); err != nil {
		return 0, err
	}
	return st.Ctim.Nano(), nil
}
