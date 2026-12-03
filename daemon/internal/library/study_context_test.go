package library

import (
	"context"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
	"unicode/utf16"

	"github.com/walkerkiller/coursive/daemon/internal/store"
)

func TestStudyContextSelectionTimesAndVisibility(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	imported, e := l.ImportCanvasAsset(ctx, "lec:one", "selection.md", strings.NewReader("前😀后选中内容\n不要把未选段送给模型"))
	if e != nil {
		t.Fatal(e)
	}
	d, _ := l.CanvasDocument(ctx, "lec:one", nil)
	source := imported.Objects[0]
	source.ID = "selection"
	source.Title = "实验要求"
	d.Objects = append(d.Objects, source)
	hidden := source
	hidden.ID = "hidden"
	hidden.Layer = "hidden"
	hidden.Text = "不应读取的秘密课程内容"
	d.Objects = append(d.Objects, hidden)
	d.Layers = append(d.Layers, StudyLayer{ID: "hidden", Name: "隐藏"})
	d, e = l.CanvasDocument(ctx, "lec:one", &d)
	if e != nil {
		t.Fatal(e)
	}
	e = l.Store.ReplaceSegments(ctx, "one", []store.Segment{{Idx: 0, StartMs: 0, EndMs: 5000, Text: "很久以前的讲解"}, {Idx: 1, StartMs: 512000, EndMs: 550000, Text: "缓存失效需读取主存"}})
	if e != nil {
		t.Fatal(e)
	}
	q := StudyContextRequest{Revision: d.Revision, Objects: []string{"selection", "lecture"}, Selection: StudySelection{ObjectID: "selection", Start: 3, End: 6}, ObjectVideoMs: map[string]int64{"lecture": 530000}}
	c, e := l.CanvasContext(ctx, "lec:one", q)
	if e != nil {
		t.Fatal(e)
	}
	if len(c.Sources) != 2 || c.Sources[0].Text != "后选中" || !strings.Contains(c.Sources[1].Text, "缓存失效") || strings.Contains(c.Sources[1].Text, "以前") {
		t.Fatalf("context: %+v", c)
	}
	a := c.Sources[0].Anchor
	if a.WorkspaceID != "lec:one" || a.ObjectID != "selection" || a.Start != 3 || a.End != 6 || a.Fingerprint == "" {
		t.Fatal(a)
	}
	d.Camera.X += 900
	d.Camera.Z = 2
	d, e = l.CanvasDocument(ctx, "lec:one", &d)
	if e != nil {
		t.Fatal(e)
	}
	q.Revision = d.Revision
	c2, e := l.CanvasContext(ctx, "lec:one", q)
	if e != nil || c2.Sources[0].Anchor.Fingerprint != a.Fingerprint {
		t.Fatal(e, c2)
	}
	q.ObjectVideoMs = nil
	q.Objects = []string{"hidden"}
	q.Selection = StudySelection{}
	if _, e = l.CanvasContext(ctx, "lec:one", q); !errors.Is(e, ErrStudyInvalid) {
		t.Fatal("hidden material exposed", e)
	}
	q.Objects = []string{"selection"}
	q.Selection = StudySelection{ObjectID: "selection", Start: 2, End: 3}
	if _, e = l.CanvasContext(ctx, "lec:one", q); !errors.Is(e, ErrStudyInvalid) {
		t.Fatal("split surrogate accepted", e)
	}
	q.Selection = StudySelection{ObjectID: "selection", Region: []float64{.1, .1, .3, .3}}
	c, e = l.CanvasContext(ctx, "lec:one", q)
	if e != nil || c.Sources[0].Text != "" || c.Sources[0].Availability != "vision_required" {
		t.Fatal("region leaked entire text", e, c)
	}
	q.Revision--
	if _, e = l.CanvasContext(ctx, "lec:one", q); !errors.Is(e, ErrStudyConflict) {
		t.Fatal("stale context accepted", e)
	}
}

func TestRecordingContextFollowsSelectedCourseMedia(t *testing.T) {
	l, segments := reviewFixture(t)
	ctx := t.Context()
	lecture, err := l.Store.Lecture(ctx, "one")
	if err != nil {
		t.Fatal(err)
	}
	videoPath := lecture.Dir + "/source.mp4"
	if err := os.WriteFile(filepath.Join(l.Root, videoPath), []byte("original video"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := l.Store.PutAsset(ctx, store.Asset{LectureID: lecture.ID, Kind: "video", Path: videoPath}); err != nil {
		t.Fatal(err)
	}
	book, err := l.CreateCanvas(ctx, "Recordings", []string{"os"}, "")
	if err != nil {
		t.Fatal(err)
	}
	if _, err = l.AttachLecture(ctx, book.ID, "os", lecture.ID); err != nil {
		t.Fatal(err)
	}
	imported, err := l.ImportCanvasMaterial(ctx, book.ID, videoPath)
	if err != nil {
		t.Fatal(err)
	}
	doc, err := l.CanvasDocument(ctx, book.ID, nil)
	if err != nil {
		t.Fatal(err)
	}
	doc.Objects = append(doc.Objects, imported.Objects...)
	doc, err = l.CanvasDocument(ctx, book.ID, &doc)
	if err != nil {
		t.Fatal(err)
	}
	if len(doc.Objects) != 2 {
		t.Fatalf("expected a course stream and its original, got %v", doc.Objects)
	}
	for _, card := range doc.Objects {
		t.Run(card.ID, func(t *testing.T) {
			query := StudyContextRequest{Revision: doc.Revision, Objects: []string{card.ID}, VideoRanges: map[string][]int64{card.ID: {4500, 6500}}}
			result, err := l.CanvasContext(ctx, book.ID, query)
			if err != nil || len(result.Sources) != 1 {
				t.Fatal(err, result)
			}
			source := result.Sources[0]
			if source.ID != "object-"+card.ID || source.Anchor.WorkspaceID != book.ID || source.Anchor.TimeStartMs != 4500 || source.Anchor.TimeEndMs != 6500 ||
				source.Availability != "timestamped_transcript" || !strings.Contains(source.Text, segments[1].Text) || strings.Contains(source.Text, segments[0].Text) {
				t.Fatalf("wrong recording window or owner: %+v", source)
			}
		})
	}
	// A different mounted course must not give a stale recording new access
	// to its previous owner's transcript.
	if err := l.Store.UpsertCourse(ctx, store.Course{ID: "other", Title: "Other"}); err != nil {
		t.Fatal(err)
	}
	other := []string{"other"}
	if _, err := l.PatchCanvas(ctx, book.ID, CanvasPatch{PackIDs: &other}); err != nil {
		t.Fatal(err)
	}
	for _, card := range doc.Objects {
		result, err := l.CanvasContext(ctx, book.ID, StudyContextRequest{Revision: doc.Revision, Objects: []string{card.ID}})
		if !errors.Is(err, ErrStudyInvalid) || len(result.Sources) != 0 {
			t.Fatalf("recording from unmounted course: %+v, %v", result, err)
		}
	}
	original, err := os.ReadFile(filepath.Join(l.Root, videoPath))
	if err != nil || string(original) != "original video" {
		t.Fatal("original video changed", err)
	}
}

func TestCourseLabelsDoNotLendCaptionsToAnUnrelatedVideo(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := t.Context()
	lecture, err := l.Store.Lecture(ctx, "one")
	if err != nil {
		t.Fatal(err)
	}
	original := lecture.Dir + "/extra.mp4"
	if err := os.WriteFile(filepath.Join(l.Root, original), []byte("another recording"), 0600); err != nil {
		t.Fatal(err)
	}
	book, err := l.CreateCanvas(ctx, "Local video", []string{"os"}, "")
	if err != nil {
		t.Fatal(err)
	}
	file, err := l.ImportCanvasMaterial(ctx, book.ID, original)
	if err != nil {
		t.Fatal(err)
	}
	local, err := l.ImportCanvasAsset(ctx, book.ID, "local.mp4", strings.NewReader("my clip"))
	if err != nil {
		t.Fatal(err)
	}
	local.Objects[0].OriginalPath = original
	local.Objects[0].SourceLectureID = lecture.ID
	doc, err := l.CanvasDocument(ctx, book.ID, nil)
	if err != nil {
		t.Fatal(err)
	}
	doc.Objects = append(file.Objects, local.Objects...)
	doc, err = l.CanvasDocument(ctx, book.ID, &doc)
	if err != nil {
		t.Fatal(err)
	}
	for _, card := range doc.Objects {
		result, err := l.CanvasContext(ctx, book.ID, StudyContextRequest{Revision: doc.Revision, Objects: []string{card.ID}})
		if err != nil || len(result.Sources) != 1 || result.Sources[0].Text != "" {
			t.Fatalf("unrelated recording: %+v, %v", result, err)
		}
	}
}

func TestAttachLectureWithoutLocalFilesPreservesPlaybackOrReference(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := t.Context()
	book, err := l.CreateCanvas(ctx, "Lectures", nil, "")
	if err != nil {
		t.Fatal(err)
	}
	for _, lecture := range []store.Lecture{
		{ID: "stream", CourseID: "os", Title: "Remote stream", HasPlayback: true},
		{ID: "text", CourseID: "os", Title: "Reading [1]"},
	} {
		if err := l.Store.UpsertLectures(ctx, []store.Lecture{lecture}); err != nil {
			t.Fatal(err)
		}
		if _, err := l.AttachLecture(ctx, book.ID, "os", lecture.ID); err != nil {
			t.Fatal(err)
		}
	}
	doc, err := l.CanvasDocument(ctx, book.ID, nil)
	if err != nil || len(doc.Objects) != 2 {
		t.Fatal(err, doc)
	}
	stream, link := doc.Objects[0], doc.Objects[1]
	if !stream.courseStream() || stream.SourceLectureID != "stream" || link.Type != "markdown" || !strings.Contains(link.Text, "coursive://lecture/text") {
		t.Fatalf("remote stream or course reference lost: %v", doc.Objects)
	}
}

func TestCopiedRecordingWindowsUseOnlyTheReviewedCardIDs(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := t.Context()
	doc, err := l.CanvasDocument(ctx, "lec:one", nil)
	if err != nil {
		t.Fatal(err)
	}
	copy := doc.Objects[0]
	copy.ID, copy.Title = "copied", "renamed"
	doc.Objects = append(doc.Objects, copy)
	doc, err = l.CanvasDocument(ctx, "lec:one", &doc)
	if err != nil {
		t.Fatal(err)
	}
	q := StudyContextRequest{Revision: doc.Revision, Objects: []string{"copied", "lecture"},
		VideoRanges: map[string][]int64{"copied": {22000, 23000}, "lecture": {12000, 13000}}}
	view, err := l.CanvasContext(ctx, "lec:one", q)
	if err != nil || len(view.Sources) != 2 {
		t.Fatalf("sources: %+v, %v", view, err)
	}
	for i, id := range q.Objects {
		src := view.Sources[i]
		if src.ID != "object-"+id || src.Anchor.ObjectID != id || src.Anchor.TimeStartMs != q.VideoRanges[id][0] || src.Anchor.TimeEndMs != q.VideoRanges[id][1] {
			t.Fatalf("wrong window for %s: %+v", id, src)
		}
	}
	q.Objects = []string{"copied"}
	if _, err := l.CanvasContext(ctx, "lec:one", q); !errors.Is(err, ErrStudyInvalid) {
		t.Fatalf("accepted timing for unselected recording: %v", err)
	}
}

func TestHiddenRecordingCannotSupplyTranscript(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := t.Context()
	doc, err := l.CanvasDocument(ctx, "lec:one", nil)
	if err != nil {
		t.Fatal(err)
	}
	doc.Layers = append(doc.Layers, StudyLayer{ID: "hidden", Name: "Hidden"})
	doc.Objects[0].Layer = "hidden"
	doc, err = l.CanvasDocument(ctx, "lec:one", &doc)
	if err != nil {
		t.Fatal(err)
	}
	result, err := l.CanvasContext(ctx, "lec:one", StudyContextRequest{Revision: doc.Revision, Objects: []string{"lecture"}})
	if !errors.Is(err, ErrStudyInvalid) || len(result.Sources) != 0 {
		t.Fatalf("hidden recording produced context: %+v, %v", result, err)
	}
}

func TestStudyMarkdownAndBrushPersistence(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	d, _ := l.CanvasDocument(ctx, "lec:one", nil)
	d.Objects = append(d.Objects, StudyObject{ID: "generated", Type: "markdown", Layer: "main", X: 900, W: 520, H: 440, Title: "练习", Text: "## 缓存命中与失效\n失效需访问下一层。", Sources: []StudyAnchor{{ID: "video", WorkspaceID: "lec:one", ObjectID: "lecture", Kind: "video", TimeStartMs: 512000, TimeEndMs: 550000}}})
	d.Connections = []StudyConnection{{ID: "link", From: "lecture", To: "generated", Label: "讲解依据"}}
	d.Strokes = []StudyStroke{{ID: "s", Gesture: "gesture", Layer: "main", Tool: "pen", Width: 3, Color: 0xff111111, Points: [][3]float64{{1, 2, .5}}, Brush: &StudyBrush{Family: "pencil", Opacity: .6, Pressure: .8, Smoothing: .2}}}
	d, e := l.CanvasDocument(ctx, "lec:one", &d)
	if e != nil {
		t.Fatal(e)
	}
	restored, e := l.CanvasDocument(ctx, "lec:one", nil)
	if e != nil || restored.Version != studyDocumentVersion || restored.Objects[1].Text != d.Objects[1].Text || restored.Objects[1].Sources[0].TimeStartMs != 512000 || len(restored.Connections) != 1 || restored.Strokes[0].Brush.Family != "pencil" || restored.Strokes[0].Gesture != "gesture" {
		t.Fatal(e, restored)
	}
	restored.Connections[0].To = "missing"
	if _, e = l.CanvasDocument(ctx, "lec:one", &restored); !errors.Is(e, ErrStudyInvalid) {
		t.Fatal("dangling relation accepted", e)
	}
	restored.Connections = d.Connections
	restored.Strokes[0].Brush.Opacity = 3
	if _, e = l.CanvasDocument(ctx, "lec:one", &restored); !errors.Is(e, ErrStudyInvalid) {
		t.Fatal("invalid brush accepted", e)
	}
}

func TestStudyRegionSpanUTF16(t *testing.T) {
	// "学习 😀 go" in UTF-16: 学0 习1 space2 😀3-4 space5 g6 o7.
	text := "学习 😀 go"
	boxes := []StudyTextBox{
		{Start: 0, End: 2, X: .1, Y: .1, W: .2, H: .1},
		{Start: 3, End: 5, X: .35, Y: .1, W: .1, H: .1},
		{Start: 6, End: 8, X: .1, Y: .3, W: .2, H: .1},
	}
	start, end, ok := studyRegionSpan(boxes, []float64{.3, .05, .2, .2})
	if !ok || start != 3 || end != 5 {
		t.Fatal("emoji box", start, end, ok)
	}
	if got, e := studySlice(text, start, end); e != nil || got != "😀" {
		t.Fatal(got, e)
	}
	// Both lines are covered, so the span reads across them in order.
	start, end, ok = studyRegionSpan(boxes, []float64{.05, .05, .5, .4})
	if got, _ := studySlice(text, start, end); !ok || got != text {
		t.Fatal("cross-line", got)
	}
	// A word less than half inside the region is left out.
	if _, _, ok = studyRegionSpan(boxes, []float64{.25, .05, .08, .2}); ok {
		t.Fatal("partial word selected")
	}
	if _, _, ok = studyRegionSpan(boxes, nil); ok {
		t.Fatal("no region")
	}
}

func TestStudyInkAnchorRetainsOnlyNormalizedStrokeCrop(t *testing.T) {
	a := StudyAnchor{ID: "selected-ink", Kind: "ink", StrokeIDs: []string{"stroke-a"}, InkRegion: []float64{0.1, 0.2, 0.3, 0.4}}
	if !validStudyAnchor(a) {
		t.Fatal("valid stroke crop rejected")
	}
	a.InkRegion[2] = 1.0
	if validStudyAnchor(a) {
		t.Fatal("out-of-bounds stroke crop accepted")
	}
	a.InkRegion = nil
	if !validStudyAnchor(a) {
		t.Fatal("legacy whole-stroke anchor rejected")
	}
}

func TestLargeLassoSharesExcerptBudgetAndEnforcesSourceEnvelope(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	doc, err := l.CanvasDocument(ctx, "lec:one", nil)
	if err != nil {
		t.Fatal(err)
	}
	ids := []string{}
	for i := 0; i < 25; i++ {
		id := fmt.Sprintf("card-%d", i)
		ids = append(ids, id)
		doc.Objects = append(doc.Objects, StudyObject{ID: id, Type: "markdown", Layer: "main", W: 200, H: 120, Text: strings.Repeat("A😀", 1200)})
	}
	doc, err = l.CanvasDocument(ctx, "lec:one", &doc)
	if err != nil {
		t.Fatal(err)
	}
	query := StudyContextRequest{Objects: ids[:24], Revision: doc.Revision}
	result, err := l.CanvasContext(ctx, "lec:one", query)
	if err != nil {
		t.Fatal(err)
	}
	if len(result.Sources) != 24 {
		t.Fatalf("wanted all selected sources, got %d", len(result.Sources))
	}
	total := 0
	for i, src := range result.Sources {
		total += len(utf16.Encode([]rune(src.Text)))
		if src.Anchor.ObjectID != ids[i] || src.Text == "" || !strings.HasPrefix(doc.Objects[len(doc.Objects)-25+i].Text, src.Text) || !strings.HasPrefix(src.Text, src.Anchor.Quote) {
			t.Fatalf("source %d lost its literal excerpt", i)
		}
	}
	if total > 24000 {
		t.Fatalf("spent %d UTF-16 units", total)
	}
	query.Objects = ids
	if _, err := l.CanvasContext(ctx, "lec:one", query); !errors.Is(err, ErrStudyLimit) {
		t.Fatalf("25th source: %v", err)
	}
	query.Objects = ids[:24]
	query.Selection.StrokeIDs = []string{"stroke"}
	if _, err := l.CanvasContext(ctx, "lec:one", query); !errors.Is(err, ErrStudyLimit) {
		t.Fatalf("25th (ink) source: %v", err)
	}
	query.Selection.StrokeIDs = nil
	query.Objects = append(slices.Clone(query.Objects), "lecture")
	if _, err := l.CanvasContext(ctx, "lec:one", query); !errors.Is(err, ErrStudyLimit) {
		t.Fatalf("25th (recording) source: %v", err)
	}
}

func TestQuotedAnchorAcceptsFullLectureIDWithCanvasPrefix(t *testing.T) {
	anchor := StudyAnchor{ID: "object-card", ObjectID: "card", Kind: "text", WorkspaceID: "lec:" + strings.Repeat("a", 100)}
	if !validStudyAnchor(anchor) {
		t.Fatal("canonical prefix consumed the lecture ID budget")
	}
	anchor.WorkspaceID += "a"
	if validStudyAnchor(anchor) {
		t.Fatal("accepted overlong lecture ID")
	}
}
