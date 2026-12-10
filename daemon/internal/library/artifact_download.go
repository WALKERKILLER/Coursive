package library

import (
	"errors"
	"os"
)

func (l *Library) reserveArtifactDownloadLocked(rel string) error {
	if _, busy := l.artifactDownloads[rel]; busy {
		return fileChanged(rel)
	}
	if l.artifactDownloads == nil {
		l.artifactDownloads = make(map[string]struct{})
	}
	l.artifactDownloads[rel] = struct{}{}
	return nil
}

func (l *Library) releaseArtifactDownload(rel string) {
	l.mirrorMu.Lock()
	defer l.mirrorMu.Unlock()
	delete(l.artifactDownloads, rel)
}

// A cached original stays in place. A new original may replace only a known
// empty placeholder, with both operations recorded for rollback.
func (m *mirrorTx) publishArtifactFile(root *os.Root, ready, destination string, replaceEmpty bool, rollbackHash *string) error {
	if ready == destination {
		return nil
	}
	existing, err := root.Lstat(destination)
	switch {
	case err == nil:
		if !replaceEmpty || !existing.Mode().IsRegular() || existing.Size() != 0 {
			return fileChanged(destination)
		}
		if err := m.replaceRooted(root, destination, []byte{}, nil); err != nil {
			return err
		}
	case !errors.Is(err, os.ErrNotExist):
		return err
	}
	return m.moveWithRollbackHash(root, ready, destination, rollbackHash)
}
