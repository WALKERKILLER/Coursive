package datasync

import (
	"os"
	"unsafe"

	"golang.org/x/sys/windows"
)

const changeTimeTicks = 10_000_000

// FILE_BASIC_INFO must have native alignment. A byte array on the stack
// can otherwise fail with ERROR_NOACCESS. ChangeTime also changes when a
// writer restores LastWriteTime.
type fileBasicInfo struct {
	CreationTime   int64
	LastAccessTime int64
	LastWriteTime  int64
	ChangeTime     int64
	FileAttributes uint32
	_              uint32
}

func changeTime(name string, _ os.FileInfo) (int64, error) {
	f, err := os.Open(name)
	if err != nil {
		return 0, err
	}
	defer f.Close()
	return handleChangeTime(f)
}

func handleChangeTime(f *os.File) (int64, error) {
	var info fileBasicInfo
	err := windows.GetFileInformationByHandleEx(windows.Handle(f.Fd()), windows.FileBasicInfo, (*byte)(unsafe.Pointer(&info)), uint32(unsafe.Sizeof(info)))
	return info.ChangeTime, err
}

// Use the authorized root for exchange handles. A filesystem without
// ChangeTime or a stable file index cannot supply a reusable version.
func versionOf(root *os.Root, name string, info os.FileInfo) fileVersion {
	open := os.Open
	if root != nil {
		open = root.Open
	}
	f, err := open(name)
	if err != nil {
		return fileVersion{}
	}
	defer f.Close()
	pinned, err := f.Stat()
	if err != nil || !sameRevision(info, pinned) {
		return fileVersion{}
	}
	var id windows.ByHandleFileInformation
	if windows.GetFileInformationByHandle(windows.Handle(f.Fd()), &id) != nil {
		return fileVersion{}
	}
	at, err := handleChangeTime(f)
	if err != nil {
		return fileVersion{}
	}
	return fileVersion{fileID{uint64(id.VolumeSerialNumber), uint64(id.FileIndexHigh)<<32 | uint64(id.FileIndexLow)}, info.Size(), info.ModTime().UnixNano(), at}
}
