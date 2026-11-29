package filecommit

import (
	"errors"
	"os"
	"unsafe"

	"golang.org/x/sys/windows"
)

// FILE_RENAME_INFORMATION takes a leaf name when RootDirectory is supplied.
type moveFileInformation struct {
	ReplaceIfExists uint32
	RootDirectory   windows.Handle
	FileNameLength  uint32
	FileName        [256]uint16
}

func renameExclusiveAt(source *os.File, from string, destination *os.File, to string) error {
	name, err := windows.UTF16FromString(to)
	if err != nil {
		return err
	}
	info := moveFileInformation{RootDirectory: windows.Handle(destination.Fd())}
	if len(name) > len(info.FileName) {
		return windows.ERROR_FILENAME_EXCED_RANGE
	}
	info.FileNameLength = uint32(2 * (len(name) - 1))
	copy(info.FileName[:], name)

	leaf, err := windows.NewNTUnicodeString(from)
	if err != nil {
		return err
	}
	attrs := windows.OBJECT_ATTRIBUTES{
		RootDirectory: windows.Handle(source.Fd()),
		ObjectName:    leaf,
		Attributes:    windows.OBJ_CASE_INSENSITIVE,
	}
	attrs.Length = uint32(unsafe.Sizeof(attrs))
	var handle windows.Handle
	var result windows.IO_STATUS_BLOCK
	err = windows.NtCreateFile(&handle, windows.DELETE|windows.SYNCHRONIZE, &attrs, &result, nil, 0,
		windows.FILE_SHARE_READ|windows.FILE_SHARE_WRITE|windows.FILE_SHARE_DELETE, windows.FILE_OPEN,
		windows.FILE_OPEN_REPARSE_POINT|windows.FILE_SYNCHRONOUS_IO_NONALERT|windows.FILE_OPEN_FOR_BACKUP_INTENT, 0, 0)
	if err != nil {
		return moveWindowsError(err)
	}
	defer windows.CloseHandle(handle)
	err = windows.NtSetInformationFile(handle, &result, (*byte)(unsafe.Pointer(&info)), uint32(unsafe.Sizeof(info)), windows.FileRenameInformation)
	return moveWindowsError(err)
}

func moveWindowsError(err error) error {
	if status, ok := err.(windows.NTStatus); ok {
		err = status.Errno()
	}
	if err == windows.ERROR_NOT_SUPPORTED || err == windows.ERROR_INVALID_FUNCTION || err == windows.ERROR_CALL_NOT_IMPLEMENTED {
		return errors.ErrUnsupported
	}
	return err
}
