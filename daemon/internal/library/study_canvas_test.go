package library

import (
	"context"
	"encoding/json"
	"errors"
	"github.com/walkerkiller/coursive/daemon/internal/store"
	"io"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
)

func TestRetiredCanvasCannotReplaceCourseMaterials(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := t.Context()
	good, current := memoryCanvas(t, l, "Healthy", nil)
	lecture, err := l.Store.Lecture(ctx, "one")
	if err != nil {
		t.Fatal(err)
	}
	dir := filepath.Join(l.Root, filepath.FromSlash(lecture.Dir))
	original := filepath.Join(dir, "lecture.mp4")
	if err := os.WriteFile(original, []byte("original recording"), 0600); err != nil {
		t.Fatal(err)
	}
	board := filepath.Join(dir, "study-canvas.json")
	legacy := current
	legacy.Version = 9
	legacy.Objects[0].PositionLocked = true
	legacy.Objects[0].Rotation = .35
	legacy.Strokes = []StudyStroke{{ID: "ink", Layer: "main", Tool: "pen", Anchor: legacy.Objects[0].ID, Width: 2, Points: [][3]float64{{100, 110, .65}}}}
	legacyBytes, err := json.Marshal(legacy)
	if err != nil {
		t.Fatal(err)
	}
	for _, raw := range []string{
		string(legacyBytes),
		`{"version":3,"objects":[{"type":"practice","blocks":[{"type":"exercise","text":"original prompt"}]}]}`,
		`{"version":6,"objects":[{"type":"conversation","conversation_id":"existing","w":0,"h":0}]}`,
		`{"version":100,"objects":[],"future_field":"unique content"}`,
	} {
		if err := os.WriteFile(board, []byte(raw), 0600); err != nil {
			t.Fatal(err)
		}
		list, err := l.ListCanvases(ctx, "", "", 50)
		if err != nil || len(list) != 1 || list[0].ID != good {
			t.Fatalf("healthy neighbor unavailable: %+v, %v", list, err)
		}
		for _, next := range []*StudyDocument{nil, &current} {
			if _, err := l.CanvasDocument(ctx, "lec:one", next); !errors.Is(err, ErrStudyInvalid) {
				t.Fatalf("retired canvas opened or written: %v", err)
			}
		}
		for path, want := range map[string]string{board: raw, original: "original recording"} {
			got, err := os.ReadFile(path)
			if err != nil || string(got) != want {
				t.Fatalf("%s changed: %v", filepath.Base(path), err)
			}
		}
	}
}

func TestRecordingFallbackRequiresAnExplicitUnsupportedVersion(t *testing.T) {
	l, _ := reviewFixture(t)
	lecture, err := l.Store.Lecture(t.Context(), "one")
	if err != nil {
		t.Fatal(err)
	}
	board := l.Abs(lecture.Dir + "/study-canvas.json")
	for _, tc := range []struct {
		data        string
		unsupported bool
	}{
		{`{"objects":{},"version":9}`, true},
		{`{"objects":{},"version":11}`, true},
		{`{"version":0}`, true},
		{`{"objects":{},"version":10}`, false},
		{`{"version":"9"}`, false},
		{`{"version":null}`, false},
		{`{}`, false},
		{`{"version":9`, false},
	} {
		if err := os.WriteFile(board, []byte(tc.data), 0600); err != nil {
			t.Fatal(err)
		}
		if _, err := l.CanvasDocument(t.Context(), "lec:one", nil); err == nil || errors.Is(err, ErrStudyFormat) != tc.unsupported {
			t.Errorf("%s: unexpected result %v", tc.data, err)
		}
	}
}

func TestStudyCanvasPersistenceRevisionAndLimits(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	d, e := l.CanvasDocument(ctx, "lec:one", nil)
	if e != nil {
		t.Fatal(e)
	}
	if d.Version != studyDocumentVersion || d.Revision != 0 || len(d.Objects) != 1 || !d.Objects[0].courseStream() || d.Objects[0].SourceLectureID != "one" {
		t.Fatal(d)
	}
	d.Objects[0].PDFColumn = "column-owner"
	d.Objects[0].PositionLocked = true
	d.Strokes = []StudyStroke{{ID: "s", Layer: "main", Tool: "pen", Color: 0xff111111, Width: 3, Points: [][3]float64{{1, 2, .5}, {5, 6, 1}}}}
	saved, e := l.CanvasDocument(ctx, "lec:one", &d)
	if e != nil || saved.Revision != 1 {
		t.Fatal(e, saved)
	}
	if _, e = l.CanvasDocument(ctx, "lec:one", &d); !errors.Is(e, ErrStudyConflict) {
		t.Fatal("lost update accepted", e)
	}
	again, e := l.CanvasDocument(ctx, "lec:one", nil)
	if e != nil || len(again.Strokes) != 1 || again.Strokes[0].Points[1][0] != 5 || again.Objects[0].PDFColumn != "column-owner" || !again.Objects[0].PositionLocked {
		t.Fatal(e, again)
	}
	invalid := again
	invalid.Strokes[0].Points[0][2] = 2
	if _, e = l.CanvasDocument(ctx, "lec:one", &invalid); !errors.Is(e, ErrStudyInvalid) {
		t.Fatal("pressure accepted", e)
	}
	invalid = again
	invalid.Strokes = nil
	invalid.Layers = make([]StudyLayer, 33)
	if _, e = l.CanvasDocument(ctx, "lec:one", &invalid); !errors.Is(e, ErrStudyLimit) {
		t.Fatal("layers accepted", e)
	}
	if _, e = l.CanvasDocument(ctx, "lec:missing", nil); e == nil {
		t.Fatal("missing lecture accepted")
	}
}

func TestStudyCanvasPositionLockSurvivesOldEditor(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := t.Context()
	id, doc := memoryCanvas(t, l, "Locked", nil)
	doc.Objects[0].PositionLocked = true
	saved, err := l.CanvasDocument(ctx, id, &doc)
	if err != nil {
		t.Fatal(err)
	}
	old := saved
	old.Version = 9
	old.Objects[0].PositionLocked = false
	if _, err := l.CanvasDocument(ctx, id, &old); !errors.Is(err, ErrStudyInvalid) {
		t.Fatal("old editor could unlock card", err)
	}
	found, err := l.CanvasDocument(ctx, id, nil)
	if err != nil || !found.Objects[0].PositionLocked || found.BaseHash != saved.BaseHash {
		t.Fatal("rejected write changed locked card", err)
	}
	found.Objects[0].PositionLocked = false
	unlocked, err := l.CanvasDocument(ctx, id, &found)
	if err != nil || unlocked.Objects[0].PositionLocked || unlocked.Revision != found.Revision+1 {
		t.Fatal("unlock did not persist", err)
	}
}

func TestStudyCanvasFirstUseSurvivesIndexRebuild(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	if e := l.Store.UpsertCourse(ctx, store.Course{ID: "stream-course", Title: "流媒体课程"}); e != nil {
		t.Fatal(e)
	}
	if e := l.Store.UpsertLectures(ctx, []store.Lecture{{ID: "stream-lecture", CourseID: "stream-course", Title: "尚未下载的课次", HasPlayback: true}}); e != nil {
		t.Fatal(e)
	}
	d, e := l.CanvasDocument(ctx, "lec:stream-lecture", nil)
	if e != nil {
		t.Fatal(e)
	}
	d, e = l.CanvasDocument(ctx, "lec:stream-lecture", &d)
	if e != nil {
		t.Fatal(e)
	}
	rebuilt, e := store.Open(filepath.Join(t.TempDir(), "rebuilt.db"))
	if e != nil {
		t.Fatal(e)
	}
	defer rebuilt.Close()
	restored, e := Open(l.Root, rebuilt)
	if e != nil {
		t.Fatal(e)
	}
	if _, e = restored.Reindex(ctx); e != nil {
		t.Fatal(e)
	}
	again, e := restored.CanvasDocument(ctx, "lec:stream-lecture", nil)
	if e != nil || again.Revision != d.Revision {
		t.Fatal("streamed lecture canvas lost", e, again)
	}
}
func TestStudyCanvasConcurrentSaveAndSafeAssets(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	d, e := l.CanvasDocument(ctx, "lec:one", nil)
	if e != nil {
		t.Fatal(e)
	}
	var wg sync.WaitGroup
	errs := make(chan error, 2)
	for range 2 {
		wg.Go(func() { _, e := l.CanvasDocument(ctx, "lec:one", &d); errs <- e })
	}
	wg.Wait()
	close(errs)
	wins, conflicts := 0, 0
	for e := range errs {
		if e == nil {
			wins++
		} else if errors.Is(e, ErrStudyConflict) {
			conflicts++
		} else {
			t.Fatal(e)
		}
	}
	if wins != 1 || conflicts != 1 {
		t.Fatal(wins, conflicts)
	}
	a, e := l.ImportCanvasAsset(ctx, "lec:one", "说明.md", strings.NewReader("# 课程\n测试"))
	if e != nil || len(a.Objects) != 1 || a.Objects[0].Text != "# 课程\n测试" {
		t.Fatal(a, e)
	}
	d, e = l.CanvasDocument(ctx, "lec:one", nil)
	if e != nil {
		t.Fatal(e)
	}
	d.Objects = append(d.Objects, a.Objects...)
	d, e = l.CanvasDocument(ctx, "lec:one", &d)
	if e != nil {
		t.Fatal(e)
	}
	source, e := l.CanvasSource(ctx, "lec:one", a.Objects[0].Source)
	if e != nil {
		t.Fatal(e)
	}
	source.Close()
	if _, e = l.CanvasSource(ctx, "lec:one", "../../outside"); e == nil {
		t.Fatal("traversal accepted")
	}
	_, lec, _, e := l.EnsureLecture(ctx, "one")
	if e != nil {
		t.Fatal(e)
	}
	os.Symlink(t.TempDir(), l.Abs(lec.Dir+"/study-assets/linked"))
	d.Objects[1].Source = lec.Dir + "/study-assets/linked/private.txt"
	if _, e = l.CanvasDocument(ctx, "lec:one", &d); !errors.Is(e, ErrStudyInvalid) {
		t.Fatal("symlink accepted", e)
	}
	d, e = l.CanvasDocument(ctx, "lec:one", nil)
	if e != nil {
		t.Fatal(e)
	}
	os.Symlink(t.TempDir(), l.Abs(lec.Dir+"/unsafe"))
	if _, e = l.CanvasSource(ctx, "lec:one", lec.Dir+"/unsafe/file.md"); e == nil {
		t.Fatal("symlink source accepted")
	}
	if _, e = l.ImportCanvasAsset(ctx, "lec:one", "bad.md", strings.NewReader(string([]byte{0xff}))); !errors.Is(e, ErrStudyInvalid) {
		t.Fatal(e)
	}
	if _, e = l.ImportCanvasAsset(ctx, "lec:one", "large.txt", strings.NewReader(strings.Repeat("a", 800001))); !errors.Is(e, ErrStudyLimit) {
		t.Fatal(e)
	}
}

func TestStudyImportedMarkdownKeepsOriginalAndAnchoredNote(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	const original = "# CPU\n\n**process** and process"
	imported, err := l.ImportCanvasAsset(ctx, "lec:one", "课堂 讲义.MARKDOWN", strings.NewReader(original))
	if err != nil {
		t.Fatal(err)
	}
	card := imported.Objects[0]
	if card.Type != "markdown" || !strings.HasSuffix(card.Source, "/source.markdown") {
		t.Fatal(card)
	}
	card.Text += "\n\n我的复习提要"
	start := strings.LastIndex(original, "process")
	anchor := StudyAnchor{ID: "md-0-17-24", WorkspaceID: "lec:one", Kind: "text", ObjectID: card.ID,
		Start: start, End: start + 7, Quote: "process", Fingerprint: "example"}
	note := StudyObject{ID: "note-word", Type: "markdown", Layer: "main", W: 320, H: 180,
		Title: "process", Text: "处理", Generation: "markdown-annotation", Sources: []StudyAnchor{anchor}}
	d, err := l.CanvasDocument(ctx, "lec:one", nil)
	if err != nil {
		t.Fatal(err)
	}
	d.Objects = append(d.Objects, card, note)
	if _, err := l.CanvasDocument(ctx, "lec:one", &d); err != nil {
		t.Fatal(err)
	}
	reopened, err := l.CanvasDocument(ctx, "lec:one", nil)
	if err != nil {
		t.Fatal(err)
	}
	if len(reopened.Objects) != 3 || reopened.Objects[1].Text != card.Text ||
		len(reopened.Objects[2].Sources) != 1 || reopened.Objects[2].Sources[0].Start != start ||
		reopened.Objects[2].Text != note.Text {
		t.Fatal(reopened.Objects)
	}
	file, err := l.CanvasSource(ctx, "lec:one", card.Source)
	if err != nil {
		t.Fatal(err)
	}
	defer file.Close()
	raw, err := io.ReadAll(file)
	if err != nil || string(raw) != original {
		t.Fatalf("imported source changed: %q, %v", raw, err)
	}
}

func TestStudyCanvasSameRevisionRemoteReplacementCannotOverwrite(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	d, e := l.CanvasDocument(ctx, "lec:one", nil)
	if e != nil {
		t.Fatal(e)
	}
	d, e = l.CanvasDocument(ctx, "lec:one", &d)
	if e != nil {
		t.Fatal(e)
	}
	remote := d
	remote.Objects = append([]StudyObject{}, d.Objects...)
	remote.Objects[0].Title = "other device"
	remote.BaseHash = ""
	b, e := json.Marshal(remote)
	if e != nil {
		t.Fatal(e)
	}
	lec, _ := l.Store.Lecture(ctx, "one")
	p := filepath.Join(l.Root, lec.Dir, "study-canvas.json")
	os.WriteFile(p, b, 0600)
	if _, e = l.CanvasDocument(ctx, "lec:one", &d); !errors.Is(e, ErrStudyConflict) {
		t.Fatal("same revision but different content was overwritten", e)
	}
	got, _ := os.ReadFile(p)
	if string(got) != string(b) {
		t.Fatal("remote content changed on rejection")
	}
}

func TestConnectionsSurviveCanvasSaveAndLegacyRead(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	doc, err := l.CanvasDocument(ctx, "lec:one", nil)
	if err != nil {
		t.Fatal(err)
	}
	doc.Objects[0].HeaderTitle = "Recording"
	doc.Objects = append(doc.Objects, StudyObject{ID: "card", Type: "markdown", Layer: "main", W: 200, H: 130})
	link := StudyConnection{ID: "edge", From: "lecture", To: "card", FromEdge: "right", ToEdge: "left", Label: "Chapter", Direction: "both", Color: 0xff555555, ShowLabel: true}
	saved, err := l.CanvasDocument(ctx, "lec:one", &doc)
	if err != nil {
		t.Fatal(err)
	}
	draft, err := l.CreateDraft(ctx, "lec:one", CanvasDraft{
		BaseRevision: saved.Revision, Title: "Link", Author: DraftAuthor{Kind: "builtin", ID: "c", Label: "C"},
		Operations: []DraftOperation{{ID: "connect", Kind: "connect", Connection: &link}},
	})
	if err != nil {
		t.Fatal(err)
	}
	applied, err := l.ApplyDraft(ctx, "lec:one", draft.ID, nil)
	if err != nil {
		t.Fatal(err)
	}
	link.CommitID = applied.Commit.ID
	saved, err = l.CanvasDocument(ctx, "lec:one", nil)
	if err != nil {
		t.Fatal(err)
	}
	link.ToEdge = "bottom"
	saved.Connections[0] = link
	saved, err = l.CanvasDocument(ctx, "lec:one", &saved)
	if err != nil {
		t.Fatal(err)
	}
	reopened, err := l.CanvasDocument(ctx, "lec:one", nil)
	if err != nil || len(reopened.Connections) != 1 || reopened.Connections[0] != link || reopened.Objects[0].HeaderTitle != "Recording" {
		t.Fatalf("reopened connector or header changed: %+v, %v", reopened, err)
	}
	for _, invalid := range []StudyConnection{
		{ID: "new-edge", From: "lecture", To: "card", FromEdge: "top"},
		{ID: "new-edge", From: "lecture", To: "card", FromEdge: "middle", ToEdge: "left"},
		{ID: "new-edge", From: "lecture", To: "card", Direction: "invalid"},
	} {
		saved.Connections = []StudyConnection{invalid}
		if _, err := l.CanvasDocument(ctx, "lec:one", &saved); !errors.Is(err, ErrStudyInvalid) {
			t.Fatalf("accepted invalid connector %+v: %v", invalid, err)
		}
	}
}
