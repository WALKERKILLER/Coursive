package library

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"os"
	"strings"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/canvas"
	"github.com/walkerkiller/coursive/daemon/internal/vault/filecommit"
)

// Each installation writes only its own file. A simultaneous offline read on
// another device survives directory replication without a shared-file conflict.
func (l *Library) StudyReadingPosition(ctx context.Context, board, material, device string, next *ReadingPosition) (*ReadingPosition, error) {
	if !canvas.HexKey(material, 64) || (next != nil && (!canvas.HexKey(device, 12) || !next.Valid())) {
		return nil, ErrStudyInvalid
	}
	defer l.entities.Acquire(l.boardKey(board))()
	root, dir, err := l.studyRoot(ctx, board)
	if err != nil {
		return nil, err
	}
	defer root.Close()
	dir += "/study-reading/" + material
	if err = canvas.CheckedStudyDir(root, dir, next != nil); err != nil {
		if next == nil && errors.Is(err, os.ErrNotExist) {
			return nil, nil
		}
		return nil, err
	}
	folder, err := root.Open(dir)
	if err != nil {
		return nil, err
	}
	defer folder.Close()
	entries, err := folder.ReadDir(-1)
	if err != nil {
		return nil, err
	}
	var latest *ReadingPosition
	var winner string
	for _, entry := range entries {
		name := entry.Name()
		if !entry.Type().IsRegular() || !strings.HasSuffix(name, ".json") || !canvas.HexKey(strings.TrimSuffix(name, ".json"), 12) {
			continue
		}
		f, err := root.Open(dir + "/" + name)
		if err != nil {
			return nil, err
		}
		var p ReadingPosition
		err = json.NewDecoder(io.LimitReader(f, 8192)).Decode(&p)
		f.Close()
		if err != nil || !p.Valid() || p.Updated <= 0 || p.Updated >= 1<<62 {
			continue
		}
		if latest == nil || p.Updated > latest.Updated || (p.Updated == latest.Updated && name > winner) {
			latest, winner = &p, name
		}
	}
	if next == nil {
		return latest, nil
	}
	p := *next
	p.Updated = time.Now().UnixMilli()
	if latest != nil {
		p.Updated = latest.Updated
		if p == *latest {
			return latest, nil
		}
		p.Updated = max(time.Now().UnixMilli(), latest.Updated+1)
	}
	b, err := json.Marshal(p)
	if err == nil {
		err = filecommit.PrivateBytes(root, dir+"/"+device+".json", b)
	}
	return &p, err
}
