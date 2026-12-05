package library

import (
	"context"
	"errors"
	"os"
	"strings"
	"testing"
)

func TestMaterialPassagesReadBoundedTextAndOnlyPreparedPDF(t *testing.T) {
	lib, _ := reviewFixture(t)
	ctx := context.Background()
	n, err := lib.CreateCanvas(ctx, "阅读", nil)
	if err != nil {
		t.Fatal(err)
	}
	for name, text := range map[string]string{"note.md": "甲😀后续", "paper.pdf": "PDF fixture"} {
		if _, err := lib.UploadFolderMaterial(ctx, n.ID, name, strings.NewReader(text)); err != nil {
			t.Fatal(err)
		}
	}
	a, err := lib.MaterialPassage(ctx, n.ID, "note.md", 1, 2, nil)
	if err != nil || a.Text != "😀" || a.NextOffset != 3 {
		t.Fatal(a, err)
	}
	if _, err = lib.MaterialPassage(ctx, n.ID, "note.md", 2, 2, nil); !errors.Is(err, ErrStudyInvalid) {
		t.Fatal(err)
	}
	b, err := lib.MaterialPassage(ctx, n.ID, "note.md", 1, 2, nil)
	if err != nil || a.Fingerprint != b.Fingerprint {
		t.Fatal(b, err)
	}
	parser := new(fixtureParser)
	if _, err = lib.MaterialPassage(ctx, n.ID, "paper.pdf", 0, 8, parser); !errors.Is(err, os.ErrNotExist) || parser.count.Load() != 0 {
		t.Fatal(err)
	}
	if _, err = lib.PrepareFolderPDF(ctx, n.ID, "paper.pdf", parser); err != nil {
		t.Fatal(err)
	}
	b, err = lib.MaterialPassage(ctx, n.ID, "paper.pdf", 0, 8, parser)
	if err != nil || b.Text != "Prepared" || parser.count.Load() != 1 {
		t.Fatal(b, err)
	}
}
