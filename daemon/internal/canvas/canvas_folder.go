package canvas

import (
	"io/fs"
	"os"
	"strings"
	"unicode"
	"unicode/utf8"
)

func ValidMaterialPath(rel string, allowRoot bool) bool {
	if rel == "" {
		return allowRoot
	}
	if !utf8.ValidString(rel) || len(rel) > 4096 || !fs.ValidPath(rel) || strings.Count(rel, "/") >= 96 {
		return false
	}
	for _, part := range strings.Split(rel, "/") {
		if len(part) > 255 || strings.HasPrefix(part, ".") || strings.HasSuffix(part, ".") || strings.HasSuffix(part, " ") ||
			strings.ContainsAny(part, `\:*?"<>|`) || strings.IndexFunc(part, unicode.IsControl) >= 0 {
			return false
		}
		base, _, _ := strings.Cut(part, ".")
		switch strings.ToUpper(strings.TrimRight(base, " ")) {
		case "CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$", "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8", "COM9", "COM¹", "COM²", "COM³", "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9", "LPT¹", "LPT²", "LPT³":
			return false
		}
	}
	return true
}

// Pin each directory independently. A symlink swap inside the library must
// never redirect a material operation to a sibling canvas or a private sidecar.
func OpenMaterialDirectory(root *os.Root, rel string) (*os.Root, error) {
	dir, err := root.OpenRoot(".")
	if err != nil {
		return nil, err
	}
	if rel == "" || rel == "." {
		return dir, nil
	}
	for _, part := range strings.Split(rel, "/") {
		before, err := dir.Lstat(part)
		if err != nil || !before.IsDir() {
			dir.Close()
			if err == nil {
				err = ErrStudyInvalid
			}
			return nil, err
		}
		next, err := dir.OpenRoot(part)
		dir.Close()
		if err != nil {
			return nil, err
		}
		after, err := next.Stat(".")
		if err != nil || !os.SameFile(before, after) {
			next.Close()
			return nil, ErrStudyInvalid
		}
		dir = next
	}
	return dir, nil
}
