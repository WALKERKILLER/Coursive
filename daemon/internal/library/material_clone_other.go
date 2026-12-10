//go:build !darwin

package library

import "os"

func cloneMaterialSnapshot(_ *os.File, _ *os.Root, _ string) (bool, error) { return false, nil }
