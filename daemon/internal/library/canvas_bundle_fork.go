package library

import (
	"context"
	"encoding/json"
	"path"
	"strings"
)

func (l *Library) captureBundleFork(ctx context.Context, out *bundleSnapshot, op *DraftOperation, withMedia bool) error {
	h, err := l.resolveCanvas(ctx, op.Fork.SourceCanvasID)
	if err != nil {
		return err
	}
	defer h.Root.Close()
	snap, err := l.readForkSnapshot(ctx, h, op.Fork.SourceCardID)
	if err != nil {
		return err
	}
	c := &snap.Card
	folder := "assets/fork-snapshots/" + studyID()
	original, err := l.bundleRecording(ctx, h, c, withMedia)
	if err != nil {
		return err
	}
	if original != "" {
		c.Path = original
	}
	for _, field := range []*string{&c.Path, &c.Source} {
		rel := *field
		if rel == "" {
			continue
		}
		if !strings.HasPrefix(rel, h.Dir+"/study-assets/") && rel != original {
			return ErrStudyInvalid
		}
		target := folder + "/" + studyHash(rel)[:16] + path.Ext(rel)
		if c.Type == "pdf" {
			// The page renderer opens source.pdf beside its page previews.
			target = folder + "/" + path.Base(rel)
		}
		out.files[target] = rel
		*field = target
	}
	c.OriginalPath = ""
	c.SourceLectureID = ""
	c.PDFColumn = ""
	c.Origin = nil
	c.CommitID = ""
	c.Sources = nil
	raw, err := json.Marshal(snap)
	if err != nil {
		return err
	}
	op.ForkSnapshot = folder + "/snapshot.json"
	out.json[op.ForkSnapshot] = raw
	return nil
}
func adoptBundledFork(h CanvasHandle, d *StudyDocument, mem *StudyMemory, op DraftOperation, commit string) (*StudyMemory, error) {
	rel := op.ForkSnapshot
	if !strings.HasPrefix(rel, h.Dir+"/study-assets/fork-snapshots/") || path.Base(rel) != "snapshot.json" || checkedStudyDir(h.Root, path.Dir(rel), false) != nil {
		return mem, ErrStudyInvalid
	}
	var snap forkSnapshot
	if err := readCommitJSON(h, rel, &snap); err != nil {
		return mem, err
	}
	if snap.Origin.CanvasID != op.Fork.SourceCanvasID || snap.Origin.CardID != op.Fork.SourceCardID || op.Card == nil || cardIndex(*d, op.Card.ID) >= 0 {
		return mem, ErrStudyInvalid
	}
	if err := snap.place(*d, *op.Fork, op.Card.ID); err != nil {
		return mem, err
	}
	snap.addTo(d, commit)
	return snap.addDraftMemory(h, mem)
}
