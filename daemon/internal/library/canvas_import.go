package library

import (
	"context"
	"errors"
	"net/url"
	"os"
	"slices"
	"strings"
	"time"
)

// Prepare the cards in a private directory. Nothing under a live canvas changes until all inputs succeed.
func (l *Library) prepareCanvasFiles(ctx context.Context, r *os.Root, stage string, packs, files []string) ([]StudyObject, error) {
	if len(files) > 32 {
		return nil, ErrStudyLimit
	}
	if len(files) == 0 {
		return []StudyObject{}, nil
	}
	items, err := l.packCatalog(ctx, packs)
	if err != nil {
		return nil, err
	}
	var cards []StudyObject
	var x float64
	for _, rel := range files {
		if err := ctx.Err(); err != nil {
			return nil, err
		}
		group, err := importPackFile(ctx, r, stage, items, rel)
		if err != nil {
			return nil, err
		}
		next := x
		for i := range group.Objects {
			card := &group.Objects[i]
			card.X += x
			next = max(next, card.X+card.W+40)
		}
		cards = append(cards, group.Objects...)
		x = next
	}
	return cards, nil
}

func relocateCanvasAssets(cards []StudyObject, from, to string) {
	for i := range cards {
		card := &cards[i]
		if rest, ok := strings.CutPrefix(card.Path, from+"/"); ok {
			card.Path = to + "/" + rest
		}
		if rest, ok := strings.CutPrefix(card.Source, from+"/"); ok {
			card.Source = to + "/" + rest
		}
	}
}

// Conversions take place before acquiring the document lock. While publishing,
// reread the latest document so handwriting saved during rendering is retained.
func (l *Library) attachCanvasFiles(ctx context.Context, canvas, title string, packs, files []string, addPack, sourceLecture string) (CanvasSummary, error) {
	var empty CanvasSummary
	if title != "" && (strings.TrimSpace(title) == "" || len(strings.TrimSpace(title)) > 512) {
		return empty, ErrStudyInvalid
	}
	l.studyMu.Lock()
	h, err := l.resolveCanvas(ctx, canvas)
	l.studyMu.Unlock()
	if err != nil {
		return empty, err
	}
	defer h.Root.Close()
	originalPacks := h.meta.PackIDs
	effective := originalPacks
	patch := CanvasPatch{}
	if addPack != "" && !slices.Contains(effective, addPack) {
		packs = append(slices.Clone(effective), addPack)
	}
	if packs != nil {
		if err = l.setCanvasPacks(ctx, &h.meta, packs); err != nil {
			return empty, err
		}
		effective = packs
		patch.PackIDs = &packs
	}
	if title != "" {
		patch.Title = &title
	}
	var stage string
	var cards []StudyObject
	if sourceLecture != "" {
		lec, err := l.Store.Lecture(ctx, sourceLecture)
		if err != nil || lec.CourseID != addPack {
			return empty, ErrStudyInvalid
		}
		if lec.HasPlayback || slices.Contains(lec.Assets, "video") {
			cards = []StudyObject{courseVideoCard(studyID(), lec.ID, lec.Title)}
		} else {
			cards = []StudyObject{{ID: studyID(), Type: "markdown", Layer: "main", W: 400, H: 240, Title: lec.Title, Text: "[" + strings.NewReplacer(`\`, `\\`, "[", `\[`, "]", `\]`).Replace(lec.Title) + "](coursive://lecture/" + url.PathEscape(lec.ID) + ")", SourceLectureID: lec.ID, Generation: "lecture-reference"}}
		}
	}
	if len(files) > 0 {
		stage = h.Dir + "/.canvas-import-" + studyID()
		if err = h.Root.Mkdir(stage, 0700); err != nil {
			return empty, err
		}
		defer h.Root.RemoveAll(stage)
		cards, err = l.prepareCanvasFiles(ctx, h.Root, stage, effective, files)
		if err != nil {
			return empty, err
		}
	}
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
	current, err := l.openCanvasLocked(ctx, h.CanonicalID)
	if err != nil {
		return empty, err
	}
	defer current.Root.Close()
	if current.Dir != h.Dir || !slices.Equal(current.meta.PackIDs, originalPacks) {
		return empty, ErrStudyConflict
	}
	current.meta.PackIDs = h.meta.PackIDs
	current.meta.CourseID = h.meta.CourseID
	now := time.Now().Unix()
	patch.LastOpenedAt = &now
	rel := current.Dir + "/study-canvas.json"
	d, err := current.document()
	if err != nil {
		return empty, err
	}
	if d.BaseHash != "" && len(cards) == 0 {
		return l.patchCanvas(ctx, current, patch)
	}
	var before []byte
	if d.BaseHash != "" {
		before, err = current.Root.ReadFile(rel)
		if err != nil {
			return empty, err
		}
	}
	var imported string
	if stage != "" {
		from := stage + "/study-assets"
		if _, err := h.Root.Lstat(from); err == nil {
			if err := checkedStudyDir(current.Root, current.Dir+"/study-assets", true); err != nil {
				return empty, err
			}
			imported = current.Dir + "/study-assets/" + studyID()
			if err = current.Root.Rename(from, imported); err != nil {
				return empty, err
			}
			relocateCanvasAssets(cards, from, imported)
		} else if !errors.Is(err, os.ErrNotExist) {
			return empty, err
		}
	}
	var right float64
	for _, o := range d.Objects {
		right = max(right, o.X+o.W+40)
	}
	for i := range cards {
		cards[i].X += right
	}
	d.Objects = append(d.Objects, cards...)
	if _, err = l.saveStudy(ctx, current, d); err != nil {
		if imported != "" {
			err = errors.Join(err, current.Root.RemoveAll(imported))
		}
		return empty, err
	}
	s, err := l.patchCanvas(ctx, current, patch)
	if err == nil {
		return s, nil
	}
	l.canvasIndexDirty = true
	var restore error
	if before == nil {
		restore = current.Root.Remove(rel)
	} else {
		restore = writeStudyBytes(current.Root, rel, before)
	}
	if restore == nil && imported != "" {
		restore = current.Root.RemoveAll(imported)
	}
	return empty, errors.Join(err, restore)
}

func (l *Library) AttachCanvasMaterial(ctx context.Context, id, pack, rel string) (CanvasSummary, error) {
	if pack == "" || rel == "" {
		return CanvasSummary{}, ErrStudyInvalid
	}
	return l.attachCanvasFiles(ctx, id, "", nil, []string{rel}, pack, "")
}

func (l *Library) AttachLecture(ctx context.Context, id, pack, lecture string) (CanvasSummary, error) {
	if pack == "" || lecture == "" {
		return CanvasSummary{}, ErrStudyInvalid
	}
	return l.attachCanvasFiles(ctx, id, "", nil, nil, pack, lecture)
}
