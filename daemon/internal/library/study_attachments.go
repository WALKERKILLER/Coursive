package library

import (
	"bytes"
	"context"
	"encoding/json"
	"image/png"
	"io"

	board "github.com/walkerkiller/coursive/daemon/internal/canvas"
	"github.com/walkerkiller/coursive/daemon/internal/vault/filecommit"
)

func (l *Library) StudyAttachment(ctx context.Context, lecture, id string) (StudyAttachment, []byte, error) {
	defer l.entities.Acquire(l.boardKey(lecture))()
	root, dir, e := l.studyRoot(ctx, lecture)
	if e != nil {
		return StudyAttachment{}, nil, e
	}
	defer root.Close()
	return board.ReadStudyAttachment(root, dir, id)
}
func (l *Library) SaveStudyAttachment(ctx context.Context, lecture string, r io.Reader, selection StudySnapshotSelection) (StudyAttachment, error) {
	var a StudyAttachment
	b, e := io.ReadAll(io.LimitReader(r, StudyAttachmentLimit+1))
	if e != nil {
		return a, e
	}
	if len(b) > StudyAttachmentLimit {
		return a, ErrStudyLimit
	}
	config, e := png.DecodeConfig(bytes.NewReader(b))
	if e != nil || config.Width <= 0 || config.Height <= 0 || int64(config.Width)*int64(config.Height) > 12_000_000 {
		return a, ErrStudyInvalid
	}
	if _, e = png.Decode(bytes.NewReader(b)); e != nil {
		return a, ErrStudyInvalid
	}
	if len(selection.Bounds) != 4 || selection.Bounds[2] <= 0 || selection.Bounds[3] <= 0 || len(selection.Polygon) > 4096 || len(selection.Sources) > board.MaxStudyObjects+2 {
		return a, ErrStudyInvalid
	}
	for _, p := range selection.Polygon {
		if len(p) != 2 {
			return a, ErrStudyInvalid
		}
	}
	canvas := lecture
	if !board.IsStandalone(ctx, lecture) {
		canvas, e = l.CanvasForLecture(ctx, lecture)
		if e != nil {
			return a, e
		}
	}
	for _, s := range selection.Sources {
		if s.WorkspaceID != "" && s.WorkspaceID != canvas {
			return a, ErrStudyInvalid
		}
	}
	meta, _ := json.Marshal(selection)
	if len(meta) > StudySelectionMetadataLimit {
		return a, ErrStudyLimit
	}
	l.entities.Lock()
	defer l.entities.Unlock()
	root, dir, e := l.studyRoot(ctx, lecture)
	if e != nil {
		return a, e
	}
	defer root.Close()
	dir += "/study-assets/attachments"
	if e = board.CheckedStudyDir(root, dir, true); e != nil {
		return a, e
	}
	a = StudyAttachment{ID: board.StudyID(), SHA256: board.StudyHash(string(b)), MimeType: "image/png", Width: config.Width, Height: config.Height, Selection: selection}
	a.Resource = dir + "/" + a.ID + ".png"
	if e = filecommit.PrivateBytes(root, a.Resource, b); e != nil {
		return a, e
	}
	meta, _ = json.Marshal(a)
	e = filecommit.PrivateBytes(root, dir+"/"+a.ID+".json", meta)
	return a, e
}
