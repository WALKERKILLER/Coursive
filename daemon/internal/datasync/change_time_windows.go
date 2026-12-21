package datasync

import (
	"encoding/binary"
	"os"

	"golang.org/x/sys/windows"
)

// FILE_BASIC_INFO.ChangeTime also changes when a writer restores LastWriteTime.
func changeTime(name string, _ os.FileInfo) (int64, error) {
	f, err := os.Open(name)
	if err != nil {
		return 0, err
	}
	defer f.Close()
	var info [40]byte
	err = windows.GetFileInformationByHandleEx(windows.Handle(f.Fd()), windows.FileBasicInfo, &info[0], uint32(len(info)))
	return int64(binary.LittleEndian.Uint64(info[24:])), err
}
