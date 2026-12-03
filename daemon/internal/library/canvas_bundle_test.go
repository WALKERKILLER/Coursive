package library

import (
	"archive/zip"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"

	"github.com/walkerkiller/coursive/daemon/internal/portable"
)

func TestCanvasBundleOpensOfflineWithInkMemoryAssetAndDraft(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	id, d := memoryCanvas(t, l, "Offline", []string{"os"})
	dir := "notebooks/" + id[3:] + "/study-assets/"
	if err := os.MkdirAll(filepath.Join(l.Root, dir), 0700); err != nil {
		t.Fatal(err)
	}
	for name, contents := range map[string]string{"note.png": "derived picture", "lecture.mp4": "big recording"} {
		if err := os.WriteFile(filepath.Join(l.Root, dir, name), []byte(contents), 0600); err != nil {
			t.Fatal(err)
		}
	}
	d.Objects = append(d.Objects, StudyObject{ID: "image", Type: "image", Layer: "main", Title: "Figure", W: 120, H: 100, Path: dir + "note.png"}, StudyObject{ID: "video", Type: "video", Layer: "main", Title: "Recording", W: 120, H: 100, Path: dir + "lecture.mp4"})
	d.Strokes = []StudyStroke{{ID: "hand", Layer: "main", Anchor: "video", Tool: "pen", Color: 0xff333333, Width: 2, Points: [][3]float64{{35, 90, .62}}}}
	d, err := l.CanvasDocument(ctx, id, &d)
	if err != nil {
		t.Fatal(err)
	}
	if _, err = l.CanvasMemory(ctx, id, nil, "image", json.RawMessage(`{"summary":"L1 memory"}`)); err != nil {
		t.Fatal(err)
	}
	draft, err := l.CreateDraft(ctx, id, CanvasDraft{Title: "draft", BaseRevision: d.Revision, Author: DraftAuthor{ID: "client", Kind: "external_mcp", Label: "C"}, Operations: []DraftOperation{{ID: "add", Kind: "add", Card: &StudyObject{ID: "review", Type: "markdown", Layer: "main", W: 320, H: 200}}}})
	if err != nil {
		t.Fatal(err)
	}
	for _, media := range []bool{false, true} {
		var buf bytes.Buffer
		if err = l.ExportCanvasBundle(ctx, id, media, &buf); err != nil {
			t.Fatal(err)
		}
		archive, err := zip.NewReader(bytes.NewReader(buf.Bytes()), int64(buf.Len()))
		if err != nil {
			t.Fatal(err)
		}
		for _, file := range archive.File {
			if strings.Contains(file.Name, "notebooks/") || (!media && strings.HasSuffix(file.Name, ".mp4")) {
				t.Fatal(file.Name)
			}
		}
		other, _ := reviewFixture(t)
		target, err := other.ImportCanvasBundle(ctx, bytes.NewReader(buf.Bytes()), int64(buf.Len()))
		if err != nil {
			t.Fatal(err)
		}
		got, err := other.CanvasDocument(ctx, target.ID, nil)
		if err != nil {
			t.Fatal(err)
		}
		if target.ID == id || target.PendingDrafts != 1 || !reflect.DeepEqual(d.Strokes, got.Strokes) {
			t.Fatal(target, got.Strokes)
		}
		video := got.Objects[cardIndex(got, "video")]
		if (video.Type == "video") != media {
			t.Fatal(video)
		}
		file := got.Objects[cardIndex(got, "image")].Path
		img, err := os.ReadFile(filepath.Join(other.Root, file))
		if err != nil || string(img) != "derived picture" {
			t.Fatal(file, err)
		}
		m, err := other.CanvasMemory(ctx, target.ID, nil, "", nil)
		if err != nil || m.Cards["image"].Summary != "L1 memory" {
			t.Fatal(m, err)
		}
		accepted, err := other.ApplyDraft(ctx, target.ID, draft.ID, nil)
		if err != nil || accepted.Commit == nil {
			t.Fatal(accepted, err)
		}
	}
}

func TestRetiredBundleLeavesNotebookDirectoryUnchanged(t *testing.T) {
	l, _ := reviewFixture(t)
	id, doc := memoryCanvas(t, l, "Neighbor", nil)
	doc.Version = 9
	raw, err := json.Marshal(doc)
	if err != nil {
		t.Fatal(err)
	}
	var buf bytes.Buffer
	bundle := portable.NewCanvasBundle(&buf, "Retired")
	if err = bundle.Add("document.json", bytes.NewReader(raw)); err != nil {
		t.Fatal(err)
	}
	if err = bundle.Add("memory.json", strings.NewReader("{}")); err != nil {
		t.Fatal(err)
	}
	if err = bundle.Finish(); err != nil {
		t.Fatal(err)
	}
	if _, err = l.ImportCanvasBundle(t.Context(), bytes.NewReader(buf.Bytes()), int64(buf.Len())); !errors.Is(err, ErrStudyInvalid) {
		t.Fatalf("unexpected import result: %v", err)
	}
	entries, err := os.ReadDir(filepath.Join(l.Root, "notebooks"))
	if err != nil || len(entries) != 1 || "nb:"+entries[0].Name() != id {
		t.Fatalf("import left unexpected entries: %v, %v", entries, err)
	}
	got, err := l.CanvasDocument(t.Context(), id, nil)
	if err != nil || got.BaseHash != doc.BaseHash {
		t.Fatalf("existing canvas changed: %v", err)
	}
}

func TestInvalidCanvasBundleDoesNotPublish(t *testing.T) {
	l, _ := reviewFixture(t)
	var buf bytes.Buffer
	w := zip.NewWriter(&buf)
	for _, name := range []string{"manifest.json", "../escape", "document.json"} {
		f, _ := w.Create(name)
		f.Write([]byte("{}"))
	}
	w.Close()
	before, _ := l.ListCanvases(context.Background(), "", "", 50)
	if _, err := l.ImportCanvasBundle(context.Background(), bytes.NewReader(buf.Bytes()), int64(buf.Len())); err == nil {
		t.Fatal("bad archive")
	}
	after, err := l.ListCanvases(context.Background(), "", "", 50)
	if err != nil || len(before) != len(after) {
		t.Fatal(after, err)
	}
}

func TestOfflinePendingForkHasSelfContainedCardAndMemory(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	source, doc := memoryCanvas(t, l, "source", nil)
	target, dst := memoryCanvas(t, l, "target", nil)
	doc.Strokes = []StudyStroke{{ID: "writing", Layer: "main", Anchor: "a", Tool: "pen", Width: 2, Points: [][3]float64{{4, 3, .75}}}}
	if _, err := l.CanvasDocument(ctx, source, &doc); err != nil {
		t.Fatal(err)
	}
	if _, err := l.CanvasMemory(ctx, source, nil, "a", json.RawMessage(`{"summary":"copied"}`)); err != nil {
		t.Fatal(err)
	}
	draft, err := l.CreateDraft(ctx, target, CanvasDraft{Title: "fork", BaseRevision: dst.Revision, Author: DraftAuthor{ID: "p", Kind: "plugin", Label: "P"}, Operations: []DraftOperation{{ID: "f", Kind: "fork_card", Fork: &ForkRequest{SourceCanvasID: source, SourceCardID: "a", X: 100, Y: 200}}}})
	if err != nil {
		t.Fatal(err)
	}
	var buf bytes.Buffer
	if err = l.ExportCanvasBundle(ctx, target, false, &buf); err != nil {
		t.Fatal(err)
	}
	other, _ := reviewFixture(t)
	imported, err := other.ImportCanvasBundle(ctx, bytes.NewReader(buf.Bytes()), int64(buf.Len()))
	if err != nil {
		t.Fatal(err)
	}
	applied, err := other.ApplyDraft(ctx, imported.ID, draft.ID, nil)
	if err != nil {
		t.Fatal(err)
	}
	got, err := other.CanvasDocument(ctx, imported.ID, nil)
	if err != nil {
		t.Fatal(err)
	}
	card := got.Objects[len(got.Objects)-1]
	if card.Origin == nil || card.Origin.CanvasID != source || card.CommitID != applied.Commit.ID || got.Strokes[0].Points[0] != [3]float64{104, 203, .75} {
		t.Fatal(card, got.Strokes)
	}
	mem, err := other.CanvasMemory(ctx, imported.ID, nil, "", nil)
	if err != nil || mem.Cards[card.ID].Summary != "copied" {
		t.Fatal(mem, err)
	}
}
