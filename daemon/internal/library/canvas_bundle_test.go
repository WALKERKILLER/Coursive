package library

import (
	"archive/zip"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"os"
	"path"
	"path/filepath"
	"reflect"
	"strings"
	"testing"

	"github.com/walkerkiller/coursive/daemon/internal/portable"
	"github.com/walkerkiller/coursive/daemon/internal/store"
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

func TestExportCourseRecordingIncludesIndexedVideoOnBoardAndInPendingFork(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := t.Context()
	lec, err := l.Store.Lecture(ctx, "one")
	if err != nil {
		t.Fatal(err)
	}
	missing := path.Join(lec.Dir, "a-missing.mp4")
	original := path.Join(lec.Dir, "b-recording.mp4")
	for _, file := range []string{missing, original} {
		if err := l.Store.PutAsset(ctx, store.Asset{LectureID: "one", Kind: "video", Path: file}); err != nil {
			t.Fatal(err)
		}
	}
	const content = "recorded lecture fixture"
	if err := os.WriteFile(l.Abs(original), []byte(content), 0600); err != nil {
		t.Fatal(err)
	}
	target, dst := memoryCanvas(t, l, "target", nil)
	req := ForkRequest{SourceCanvasID: "lec:one", SourceCardID: "lecture", X: 40, Y: 50}
	draft, err := l.CreateDraft(ctx, target, CanvasDraft{
		Title: "Review recording", BaseRevision: dst.Revision, Author: DraftAuthor{ID: "p", Kind: "plugin", Label: "P"},
		Operations: []DraftOperation{{ID: "fork", Kind: "fork_card", Fork: &req}},
	})
	if err != nil {
		t.Fatal(err)
	}
	for _, tc := range []struct {
		name, canvas string
		includeMedia bool
	}{
		{"forkWithMedia", target, true},
		{"boardWithMedia", "lec:one", true},
		{"forkWithoutMedia", target, false},
		{"boardWithoutMedia", "lec:one", false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			var buf bytes.Buffer
			if err := l.ExportCanvasBundle(ctx, tc.canvas, tc.includeMedia, &buf); err != nil {
				t.Fatal(err)
			}
			receiver, _ := reviewFixture(t)
			canvas, err := receiver.ImportCanvasBundle(ctx, bytes.NewReader(buf.Bytes()), int64(buf.Len()))
			if err != nil {
				t.Fatal(err)
			}
			if tc.canvas == target {
				if _, err := receiver.ApplyDraft(ctx, canvas.ID, draft.ID, nil); err != nil {
					t.Fatal(err)
				}
			}
			doc, err := receiver.CanvasDocument(ctx, canvas.ID, nil)
			if err != nil || len(doc.Objects) == 0 {
				t.Fatalf("imported document: %v", err)
			}
			card := doc.Objects[len(doc.Objects)-1]
			if !tc.includeMedia {
				if card.Type != "markdown" || card.Generation != "offline-video" || bufContainsRecording(t, buf.Bytes()) {
					t.Fatalf("media omitted: %+v", card)
				}
				return
			}
			if card.Type != "video" || card.SourceLectureID != "" || card.OriginalPath != "" {
				t.Fatalf("not a self-contained recording: %+v", card)
			}
			f, err := receiver.CanvasVideoSource(ctx, canvas.ID, card.ID)
			if err != nil {
				t.Fatal(err)
			}
			defer f.Close()
			got, err := io.ReadAll(f)
			if err != nil || string(got) != content {
				t.Fatalf("recording bytes: %q, %v", got, err)
			}
		})
	}
}

func bufContainsRecording(t *testing.T, data []byte) bool {
	t.Helper()
	z, err := zip.NewReader(bytes.NewReader(data), int64(len(data)))
	if err != nil {
		t.Fatal(err)
	}
	for _, file := range z.File {
		if strings.HasSuffix(file.Name, ".mp4") {
			return true
		}
	}
	return false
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
	doc.Objects[0].DocumentID = "source-material"
	doc.Objects[0].Rotation = .25
	doc.Strokes = []StudyStroke{{ID: "writing", Layer: "main", Anchor: "a", Tool: "pen", Width: 2, Points: [][3]float64{{4, 3, .75}, {9, 6, .43}}}}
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
	live, err := l.ApplyDraft(ctx, target, draft.ID, nil)
	if err != nil {
		t.Fatal(err)
	}
	placed, err := l.CanvasDocument(ctx, target, nil)
	if err != nil {
		t.Fatal(err)
	}
	liveCard := placed.Objects[len(placed.Objects)-1]
	if liveCard.DocumentID != liveCard.ID || liveCard.CommitID != live.Commit.ID {
		t.Fatalf("reviewed fork did not receive its placed document ID: %+v", liveCard)
	}
	other, _ := reviewFixture(t)
	imported, err := other.ImportCanvasBundle(ctx, bytes.NewReader(buf.Bytes()), int64(buf.Len()))
	if err != nil {
		t.Fatal(err)
	}
	t.Run("retired snapshot leaves the draft pending", func(t *testing.T) {
		h, err := other.resolveCanvas(ctx, imported.ID)
		if err != nil {
			t.Fatal(err)
		}
		defer h.Root.Close()
		pending, err := readDraft(h, draft.ID)
		if err != nil {
			t.Fatal(err)
		}
		rel := pending.Operations[0].ForkSnapshot
		raw, err := h.Root.ReadFile(rel)
		if err != nil {
			t.Fatal(err)
		}
		var snap forkSnapshot
		if err = json.Unmarshal(raw, &snap); err != nil {
			t.Fatal(err)
		}
		snap.Version--
		retired, err := json.Marshal(snap)
		if err != nil {
			t.Fatal(err)
		}
		if err = writeStudyBytes(h.Root, rel, retired); err != nil {
			t.Fatal(err)
		}
		if _, err = other.ApplyDraft(ctx, imported.ID, draft.ID, nil); !errors.Is(err, ErrStudyInvalid) {
			t.Fatalf("applying a retired snapshot: %v", err)
		}
		if err = writeStudyBytes(h.Root, rel, raw); err != nil {
			t.Fatal(err)
		}
	})
	applied, err := other.ApplyDraft(ctx, imported.ID, draft.ID, nil)
	if err != nil {
		t.Fatal(err)
	}
	got, err := other.CanvasDocument(ctx, imported.ID, nil)
	if err != nil {
		t.Fatal(err)
	}
	card := got.Objects[len(got.Objects)-1]
	if card.Origin == nil || card.Origin.CanvasID != source || card.CommitID != applied.Commit.ID ||
		card.ID != liveCard.ID || card.DocumentID != card.ID || card.Rotation != .25 || liveCard.Rotation != card.Rotation ||
		got.Strokes[0].Anchor != card.ID || placed.Strokes[0].Anchor != liveCard.ID ||
		!reflect.DeepEqual(got.Strokes[0].Points, placed.Strokes[0].Points) ||
		!reflect.DeepEqual(got.Strokes[0].Points, [][3]float64{{104, 203, .75}, {109, 206, .43}}) {
		t.Fatal(card, got.Strokes)
	}
	mem, err := other.CanvasMemory(ctx, imported.ID, nil, "", nil)
	if err != nil || mem.Cards[card.ID].Summary != "copied" {
		t.Fatal(mem, err)
	}
}
