package library

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"github.com/walkerkiller/coursive/daemon/internal/store"
	"image"
	"image/color"
	"image/png"
	"os"
	"slices"
	"testing"
)

func snapshotPNG(t *testing.T) []byte {
	t.Helper()
	img := image.NewNRGBA(image.Rect(0, 0, 24, 16))
	img.Set(1, 1, color.NRGBA{R: 255, A: 255})
	var b bytes.Buffer
	if e := png.Encode(&b, img); e != nil {
		t.Fatal(e)
	}
	return b.Bytes()
}
func TestSnapshotImmutabilityAndConversationV2(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	pngBytes := snapshotPNG(t)
	selection := StudySnapshotSelection{Bounds: []float64{10, 20, 240, 160}, Sources: []StudyAnchor{{WorkspaceID: "lec:one", ID: "a", ObjectID: "old-card"}, {WorkspaceID: "lec:one", ID: "b", ObjectID: "second-card"}}}
	for _, scope := range []string{"one", "lec:other"} {
		foreign := selection
		foreign.Sources = []StudyAnchor{{ID: "a", WorkspaceID: scope, ObjectID: "old-card"}}
		if _, err := l.SaveCanvasAttachment(ctx, "lec:one", bytes.NewReader(pngBytes), foreign); !errors.Is(err, ErrStudyInvalid) {
			t.Fatalf("accepted source for %q: %v", scope, err)
		}
	}
	a, e := l.SaveCanvasAttachment(ctx, "lec:one", bytes.NewReader(pngBytes), selection)
	if e != nil {
		t.Fatal(e)
	}
	if a.Width != 24 || a.Height != 16 || a.SHA256 != studyHash(string(pngBytes)) || len(a.Selection.Sources) != 2 {
		t.Fatal(a)
	}
	for _, bad := range [][]byte{[]byte("not PNG"), append(pngBytes, make([]byte, StudyAttachmentLimit)...)} {
		if _, e := l.SaveCanvasAttachment(ctx, "lec:one", bytes.NewReader(bad), selection); e == nil {
			t.Fatal("invalid image accepted")
		}
	}
	c, e := l.CanvasConversation(ctx, "lec:one", "test", nil)
	if e != nil {
		t.Fatal(e)
	}
	c.Draft = "legacy"
	c, e = l.CanvasConversation(ctx, "lec:one", "test", &c)
	if e != nil {
		t.Fatal(e)
	}
	lec, _ := l.Store.Lecture(ctx, "one")
	original, _ := os.ReadFile(l.Abs(lec.Dir + "/study-conversations/test.json"))
	c.Version = 2
	c.ContextScope = "course"
	c.DraftAttachments = []StudyAttachment{a}
	c, e = l.CanvasConversation(ctx, "lec:one", "test", &c)
	if e != nil {
		t.Fatal(e)
	}
	backup, e := os.ReadFile(l.Abs(lec.Dir + "/study-conversations/test.pre-v2.json"))
	if e != nil || !bytes.Equal(backup, original) {
		t.Fatal("backup", e)
	}
	c.DraftAttachments = nil
	c.Turns = []StudyTurn{{ID: "turn", Question: "q", State: "done", ContextScope: "course", Attachments: []StudyAttachment{a}}}
	c, e = l.CanvasConversation(ctx, "lec:one", "test", &c)
	if e != nil {
		t.Fatal(e)
	}
	reopened, e := l.CanvasConversation(ctx, "lec:one", "test", nil)
	if e != nil || reopened.Turns[0].Attachments[0].SHA256 != a.SHA256 {
		t.Fatal(reopened, e)
	}
	_, actual, e := l.CanvasAttachment(ctx, "lec:one", a.ID)
	if e != nil || !bytes.Equal(actual, pngBytes) {
		t.Fatal("pixels changed", e)
	}
	c.Version = 1
	if _, e = l.CanvasConversation(ctx, "lec:one", "test", &c); !errors.Is(e, ErrStudyInvalid) {
		t.Fatal("downgrade", e)
	}
	c.Version = 2
	c.Turns[0].Attachments[0].Width++
	if _, e = l.CanvasConversation(ctx, "lec:one", "test", &c); e == nil {
		t.Fatal("forged metadata accepted")
	}
	if _, _, e = l.CanvasAttachment(ctx, "lec:one", "../escape"); e == nil {
		t.Fatal("traversal")
	}
	_ = os.WriteFile(l.Abs(a.Resource), []byte("changed"), 0600)
	if _, _, e = l.CanvasAttachment(ctx, "lec:one", a.ID); !errors.Is(e, ErrStudyConflict) {
		t.Fatal("corrupt hash", e)
	}
}
func TestCourseEvidenceIsolationUnicodeAndChange(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	lec, _ := l.Store.Lecture(ctx, "one")
	rel := lec.Dir + "/material.txt"
	body := "A😀计算机缓存证据\n末尾"
	if e := os.WriteFile(l.Abs(rel), []byte(body), 0600); e != nil {
		t.Fatal(e)
	}
	hits, e := l.SearchCanvasSources(ctx, "lec:one", "缓存")
	if e != nil || len(hits) == 0 {
		t.Fatal(hits, e)
	}
	source := StudyCourseSource{Path: rel}
	out, e := l.ReadCanvasSource(ctx, "lec:one", StudySourceRead{Source: source, Offset: 1, Limit: 4})
	if e != nil || out.Text != "😀计算机" || out.OffsetUnit != "rune" || out.NextOffset != 5 || out.Page != 0 {
		t.Fatal(out, e)
	}
	index := slices.IndexFunc(hits, func(hit StudyCourseSource) bool { return hit.Path == rel })
	if index < 0 || hits[index].Offset != 5 || hits[index].Snippet != "缓存证据\n末尾" {
		t.Fatalf("unexpected source position after emoji: %+v", hits)
	}
	if _, e = l.ResolveCanvasSource(ctx, "lec:one", StudySourceRead{Source: out}); e != nil {
		t.Fatal(e)
	}
	// Saved citations retain the verified identity/range; text is fetched again.
	ref := out
	ref.Text = ""
	ref.Snippet = ""
	result, _ := json.Marshal(map[string]any{"citations": []any{map[string]any{"id": "e1", "number": 1, "label": "source", "source": ref}}})
	c, _ := l.CanvasConversation(ctx, "lec:one", "citation-history", nil)
	c.Version = 2
	c.Turns = []StudyTurn{{ID: "answer", Question: "q", State: "done", Result: result}}
	if _, e = l.CanvasConversation(ctx, "lec:one", c.ID, &c); e != nil {
		t.Fatal("compact citation save", e)
	}
	resolved, e := l.ResolveCanvasSource(ctx, "lec:one", StudySourceRead{Source: ref})
	if e != nil || resolved.Text != out.Text {
		t.Fatal("compact citation resolve", resolved, e)
	}
	if e = l.Store.UpsertCourse(ctx, store.Course{ID: "other", Title: "other"}); e != nil {
		t.Fatal(e)
	}
	_ = l.Store.UpsertLectures(ctx, []store.Lecture{{ID: "two", CourseID: "other", Title: "second"}})
	_, _, _, _ = l.EnsureLecture(ctx, "two")
	if _, e = l.ReadCanvasSource(ctx, "lec:two", StudySourceRead{Source: source}); e == nil {
		t.Fatal("cross course")
	}
	if _, _, e = l.CanvasAttachment(ctx, "lec:two", "missing"); e == nil {
		t.Fatal("cross lecture snapshot")
	}
	if e = os.WriteFile(l.Abs(rel), []byte(body+"changed"), 0600); e != nil {
		t.Fatal(e)
	}
	if _, e = l.ResolveCanvasSource(ctx, "lec:one", StudySourceRead{Source: out}); !errors.Is(e, ErrStudyConflict) {
		t.Fatal("stale evidence", e)
	}
	if e = os.Remove(l.Abs(rel)); e != nil {
		t.Fatal(e)
	}
	if _, e = l.ResolveCanvasSource(ctx, "lec:one", StudySourceRead{Source: out}); e == nil {
		t.Fatal("deleted evidence")
	}
}
func TestCourseSourceSearchExcludesCanvasDocuments(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := t.Context()
	const title = "UniquelyNamedNotebook"
	if _, err := l.CreateCanvas(ctx, title, []string{"os"}, ""); err != nil {
		t.Fatal(err)
	}
	hits, err := l.SearchCanvasSources(ctx, "lec:one", title)
	if err != nil || len(hits) != 0 {
		t.Fatalf("canvas returned as a course source: %+v, %v", hits, err)
	}
}

func TestParsedEvidenceDoesNotGuessPage(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	a, e := l.ImportCourseware(ctx, "one", "slides.pptx", bytes.NewReader([]byte("fixture-original")), 1000)
	if e != nil {
		t.Fatal(e)
	}
	dir := ParsedDir(a.Path)
	_ = os.MkdirAll(l.Abs(dir), 0700)
	text := "这是一段完整的解析块原文，不能依靠前缀猜测页码。"
	_ = os.WriteFile(l.Abs(dir+"/full.md"), []byte(text), 0600)
	blocks, _ := json.Marshal([]map[string]any{{"text": text, "page_idx": 2, "type": "text"}})
	_ = os.WriteFile(l.Abs(dir+"/content_list.json"), blocks, 0600)
	if e = l.SetParse(ctx, a, &ParseInfo{State: "done", MD: dir + "/full.md"}); e != nil {
		t.Fatal(e)
	}
	full, e := l.ReadCanvasSource(ctx, "lec:one", StudySourceRead{Source: StudyCourseSource{Path: a.Path}})
	if e != nil || full.Page != 3 || full.Representation != "parsed_markdown" {
		t.Fatal(full, e)
	}
	partial, e := l.ReadCanvasSource(ctx, "lec:one", StudySourceRead{Source: StudyCourseSource{Path: a.Path}, Limit: 16})
	if e != nil || partial.Page != 0 {
		t.Fatal("heuristic page", partial, e)
	}
	// A partially decoded index must never assign a page to a citation.
	invalid, _ := json.Marshal([]any{map[string]any{"text": text, "page_idx": 2}, "damaged entry"})
	if e = os.WriteFile(l.Abs(dir+"/content_list.json"), invalid, 0600); e != nil {
		t.Fatal(e)
	}
	withoutPage, e := l.ReadCanvasSource(ctx, "lec:one", StudySourceRead{Source: StudyCourseSource{Path: a.Path}})
	if e != nil || withoutPage.Page != 0 || withoutPage.Text != text {
		t.Fatalf("damaged index should leave the passage readable without a page: %+v, %v", withoutPage, e)
	}
	_ = os.WriteFile(l.Abs(dir+"/content_list.json"), []byte("[]"), 0600)
	if _, e = l.ResolveCanvasSource(ctx, "lec:one", StudySourceRead{Source: full}); !errors.Is(e, ErrStudyConflict) {
		t.Fatal("page mapping changed", e)
	}
}

func TestTranscriptEvidenceStartsAtActualHitAndBoundsVideoTime(t *testing.T) {
	l, segs := reviewFixture(t)
	ctx := context.Background()
	lec, _ := l.Store.Lecture(ctx, "one")
	_ = os.WriteFile(l.Abs(lec.Dir+"/recording.mp4"), []byte("local video fixture"), 0600)
	hits, e := l.SearchCanvasSources(ctx, "lec:one", "TLB")
	if e != nil {
		t.Fatal(e)
	}
	var source StudyCourseSource
	for _, h := range hits {
		if h.TimeStartMs == segs[1].StartMs {
			source = h
			break
		}
	}
	if source.Path == "" || source.Offset == 0 {
		t.Fatal("missing actual hit offset", hits)
	}
	out, e := l.ReadCanvasSource(ctx, "lec:one", StudySourceRead{Source: source, Offset: source.Offset})
	if e != nil || out.TimeStartMs != segs[1].StartMs || out.VideoPath == "" {
		t.Fatal(out, e)
	}
	if _, e = l.ResolveCanvasSource(ctx, "lec:one", StudySourceRead{Source: out}); e != nil {
		t.Fatal(e)
	}
	short, e := l.ReadCanvasSource(ctx, "lec:one", StudySourceRead{Source: source, Offset: source.Offset, Limit: 1})
	if e != nil || short.TimeStartMs != 0 || short.VideoPath != "" {
		t.Fatal("timestamp advertised without words", short, e)
	}
}

func TestTranscriptReadTimeCoversLaterQuotedSentences(t *testing.T) {
	l, segs := reviewFixture(t)
	ctx := context.Background()
	lec, _ := l.Store.Lecture(ctx, "one")
	_ = os.WriteFile(l.Abs(lec.Dir+"/recording.mp4"), []byte("local video"), 0600)
	out, e := l.ReadCanvasSource(ctx, "lec:one", StudySourceRead{Source: StudyCourseSource{Path: lec.Dir + "/transcript.md", TimeStartMs: segs[0].StartMs}})
	if e != nil || out.TimeStartMs != segs[0].StartMs || out.TimeEndMs != segs[1].EndMs || out.VideoPath == "" {
		t.Fatal(out, e)
	}
	resolved, e := l.ResolveCanvasSource(ctx, "lec:one", StudySourceRead{Source: out})
	if e != nil || resolved.TimeEndMs != out.TimeEndMs {
		t.Fatal(resolved, e)
	}
}
