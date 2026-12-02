package library

import (
	"context"
	"errors"
	"io"
	"os"
	"path/filepath"
	"strings"
)

// The caller supplies an already-validated descriptor. Published snapshots
// never share mutable file data with the original.
func copyMaterialSnapshot(ctx context.Context, source *os.File, dest *os.Root, name string) error {
	before, err := source.Stat()
	if err != nil {
		return err
	}
	if !before.Mode().IsRegular() || before.Size() > LocalVideoLimit {
		return ErrStudyLimit
	}
	if err := ctx.Err(); err != nil {
		return err
	}
	if cloned, err := cloneMaterialSnapshot(source, dest, name); err != nil {
		return err
	} else if !cloned {
		f, err := dest.OpenFile(name, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0600)
		if err != nil {
			return err
		}
		read := io.NewSectionReader(source, 0, before.Size())
		n, err := io.Copy(f, localUploadReader{ctx, read})
		if err == nil && n != before.Size() {
			err = io.ErrUnexpectedEOF
		}
		if err == nil {
			err = f.Sync()
		}
		if err = errors.Join(err, f.Close()); err != nil {
			dest.Remove(name)
			return err
		}
	}
	after, err := source.Stat()
	if err == nil && (before.Size() != after.Size() || !before.ModTime().Equal(after.ModTime())) {
		err = ErrStudyConflict
	}
	if err == nil {
		err = ctx.Err()
	}
	if err != nil {
		dest.Remove(name)
	}
	return err
}

func studyImportKind(name string) (string, string) {
	ext := strings.ToLower(filepath.Ext(name))
	kind := ""
	switch ext {
	case ".png", ".jpg", ".jpeg", ".webp", ".gif":
		kind = "image"
	case ".pdf":
		kind = "pdf"
	case ".doc", ".docx", ".ppt", ".pptx":
		kind = "office"
	case ".txt", ".md", ".markdown", ".srt", ".vtt":
		kind = "text"
	case ".mp4", ".mov", ".m4v", ".webm", ".mkv":
		kind = "video"
	default:
		kind = "file"
		// Keep the stored leaf portable; the user's display name belongs to the card.
		if len(ext) > 20 || strings.Trim(ext, ".abcdefghijklmnopqrstuvwxyz0123456789_+-") != "" {
			ext = ".bin"
		}
		if ext == "." {
			ext = ""
		}
	}
	return kind, ext
}

// Folder placement gets its own immutable asset. A large video or generic
// attachment does not go through the document converter's scratch space.
func (l *Library) PlaceFolderMaterial(ctx context.Context, id, rel string) (StudyImport, error) {
	file, err := l.OpenFolderMaterial(ctx, id, rel)
	if err != nil {
		return StudyImport{}, err
	}
	defer file.Close()
	name := filepath.Base(rel)
	kind, ext := studyImportKind(name)
	if kind != "video" && kind != "file" {
		return l.ImportCanvasAsset(ctx, id, name, file, true)
	}
	l.studyMu.Lock()
	h, err := l.resolveCanvas(ctx, id)
	l.studyMu.Unlock()
	if err != nil {
		return StudyImport{}, err
	}
	defer h.Root.Close()
	parent, err := openMaterialDirectory(h.Root, h.Dir)
	if err != nil {
		return StudyImport{}, err
	}
	defer parent.Close()
	if err := parent.Mkdir("study-assets", 0700); err != nil && !errors.Is(err, os.ErrExist) {
		return StudyImport{}, err
	}
	assets, err := openMaterialDirectory(parent, "study-assets")
	if err != nil {
		return StudyImport{}, err
	}
	defer assets.Close()
	batch := studyID()
	stage := "." + batch
	if err = assets.Mkdir(stage, 0700); err != nil {
		return StudyImport{}, err
	}
	defer assets.RemoveAll(stage)
	tmp, err := openMaterialDirectory(assets, stage)
	if err != nil {
		return StudyImport{}, err
	}
	leaf := "source" + ext
	err = copyMaterialSnapshot(ctx, file, tmp, leaf)
	tmp.Close()
	if err != nil {
		return StudyImport{}, err
	}
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
	current, err := openMaterialDirectory(h.Root, h.Dir+"/study-assets")
	if err != nil {
		return StudyImport{}, err
	}
	defer current.Close()
	a, err := assets.Stat(".")
	if err != nil {
		return StudyImport{}, err
	}
	b, err := current.Stat(".")
	if err != nil || !os.SameFile(a, b) {
		return StudyImport{}, ErrStudyConflict
	}
	if err := moveMaterialEntry(assets, stage, current, batch); err != nil {
		return StudyImport{}, err
	}
	source := h.Dir + "/study-assets/" + batch + "/" + leaf
	card := StudyObject{ID: studyID(), Type: kind, Layer: "main", Title: Sanitize(name, "素材"), W: 600, H: 440, Path: source, Source: source, DocumentID: batch}
	if kind == "file" {
		card.Type, card.Generation = "text", "file-original"
		card.W, card.H = 340, 112
	}
	return StudyImport{Objects: []StudyObject{card}}, nil
}
