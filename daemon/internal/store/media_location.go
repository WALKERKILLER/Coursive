package store

import (
	"context"
	"path/filepath"
	"strings"
)

// RelocateMedia follows links to videos inside a library that moved.
func (s *Store) RelocateMedia(ctx context.Context, from, to string) error {
	prefix := func(dir string) string {
		return strings.TrimSuffix(filepath.Clean(dir), string(filepath.Separator)) + string(filepath.Separator)
	}
	from, to = prefix(from), prefix(to)
	_, err := s.DB.ExecContext(ctx, `UPDATE device.media_bindings SET path=?||substr(path,length(?)+1) WHERE substr(path,1,length(?))=?`, to, from, from, from)
	return err
}
