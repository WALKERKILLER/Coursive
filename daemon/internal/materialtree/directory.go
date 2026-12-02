// Package materialtree defines the portable on-disk marker for user-created
// material directories. Its only payload is the existence of the directory.
package materialtree

import (
	"encoding/hex"
	"io/fs"
	"strings"
)

const Marker = ".coursive-directory"

// IsMarker accepts library-relative paths, never cache or private directories.
func IsMarker(rel string) bool {
	if !strings.HasSuffix(rel, "/"+Marker) || !fs.ValidPath(rel) || strings.ContainsAny(rel, "\\:") {
		return false
	}
	parts := strings.Split(rel, "/")
	if len(parts) < 5 || parts[2] != "materials" {
		return false
	}
	for _, p := range parts[:len(parts)-1] {
		if strings.HasPrefix(p, ".") {
			return false
		}
	}
	switch parts[0] {
	case "courses":
		return true
	case "notebooks":
		b, err := hex.DecodeString(parts[1])
		return err == nil && len(b) == 16 && strings.ToLower(parts[1]) == parts[1]
	}
	return false
}
