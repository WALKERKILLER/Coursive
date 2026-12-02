package datasync

import (
	"os"
	"unsafe"

	"golang.org/x/sys/windows"
)

func removeEmptyDirectoryAt(parent *os.File, name string) {
	child, err := windows.NewNTUnicodeString(name)
	if err != nil {
		return
	}
	attrs := windows.OBJECT_ATTRIBUTES{RootDirectory: windows.Handle(parent.Fd()), ObjectName: child}
	attrs.Length = uint32(unsafe.Sizeof(attrs))
	var handle windows.Handle
	var status windows.IO_STATUS_BLOCK
	// Open the directory itself without traversing a reparse point. The kernel
	// checks that it is empty when marking this particular handle for deletion.
	err = windows.NtCreateFile(&handle, windows.DELETE, &attrs, &status, nil, 0,
		windows.FILE_SHARE_READ|windows.FILE_SHARE_WRITE|windows.FILE_SHARE_DELETE,
		windows.FILE_OPEN, windows.FILE_DIRECTORY_FILE|windows.FILE_OPEN_REPARSE_POINT, 0, 0)
	if err == nil {
		defer windows.CloseHandle(handle)
		remove := byte(1)
		_ = windows.NtSetInformationFile(handle, &status, &remove, 1, windows.FileDispositionInformation)
	}
}
