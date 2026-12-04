package library

import (
	"errors"
	"os"

	"golang.org/x/sys/unix"
)

func cloneMaterialSnapshot(src *os.File, dest *os.Root, name string) (bool, error) {
	dir, err := dest.Open(".")
	if err != nil {
		return false, err
	}
	defer dir.Close()
	err = unix.Fclonefileat(int(src.Fd()), int(dir.Fd()), name, 0)
	if errors.Is(err, unix.ENOTSUP) || errors.Is(err, unix.EXDEV) || errors.Is(err, unix.ENOSYS) {
		return false, nil
	}
	return err == nil, err
}
