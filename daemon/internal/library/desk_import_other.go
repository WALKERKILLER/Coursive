//go:build !darwin && !linux && !windows

package library

import "os"

func deskSourceOpenFlags() int     { return os.O_RDONLY }
func deskReparse(os.FileInfo) bool { return true }

func deskFileIdentity(*os.File) (string, error) { return "", ErrStudyInvalid }
func singleDeskSource(*os.File) bool            { return false }
