package library

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/store"
)

func memoryCanvas(t *testing.T, l *Library, title string, packs []string) (string, StudyDocument) {
	t.Helper()
	ctx := context.Background()
	n, err := l.CreateCanvas(ctx, title, packs, "")
	if err != nil {
		t.Fatal(err)
	}
	d, err := l.CanvasDocument(ctx, n.ID, nil)
	if err != nil {
		t.Fatal(err)
	}
	d.Objects = []StudyObject{{ID: "a", Type: "markdown", Layer: "main", W: 200, H: 100, Title: title, Text: "trigram hit"}, {ID: "b", Type: "markdown", Layer: "main", W: 200, H: 100, X: 300, Title: "card B"}}
	d.Connections = []StudyConnection{{ID: "ab", From: "a", To: "b"}}
	d, err = l.CanvasDocument(ctx, n.ID, &d)
	if err != nil {
		t.Fatal(err)
	}
	return n.ID, d
}

func TestMemoryConcurrentPatchAndIndexScope(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	local, d := memoryCanvas(t, l, "here", []string{"os"})
	other, _ := memoryCanvas(t, l, "near", []string{"os"})
	global, _ := memoryCanvas(t, l, "far", nil)
	if err := l.Store.ReplaceSegments(ctx, "one", []store.Segment{{Text: "raw trigram hit"}}); err != nil {
		t.Fatal(err)
	}
	var wg sync.WaitGroup
	for field, value := range map[string]string{"summary": "local memory", "mastery": "learning", "open_questions": "why trigram?"} {
		wg.Add(1)
		go func() {
			defer wg.Done()
			var v any = value
			if field == "open_questions" {
				v = []string{value}
			}
			raw, _ := json.Marshal(map[string]any{field: v})
			if _, err := l.CanvasMemory(ctx, local, nil, "a", raw); err != nil {
				t.Error(err)
			}
		}()
	}
	wg.Wait()
	mem, err := l.CanvasMemory(ctx, local, nil, "", nil)
	if err != nil || mem.Revision != 3 || mem.Cards["a"].Mastery != "learning" || mem.Cards["a"].Summary != "local memory" || len(mem.Cards["a"].OpenQuestions) != 1 || len(mem.Clusters) != 1 {
		t.Fatal(mem, err)
	}
	if _, err = l.CanvasMemory(ctx, local, nil, "missing", json.RawMessage(`{"mastery":"learning"}`)); !errors.Is(err, ErrStudyInvalid) {
		t.Fatal(err)
	}
	after, _ := l.CanvasDocument(ctx, local, nil)
	if after.Revision != d.Revision {
		t.Fatal("memory changed document revision")
	}
	hits, err := l.UnifiedSearch(ctx, "trigram", local, "", 20)
	if err != nil {
		t.Fatal(err)
	}
	if len(hits) != 4 || hits[0].CanvasID != local || hits[1].CanvasID != other || hits[2].Kind != "transcript" || hits[3].CanvasID != global {
		t.Fatalf("unexpected ranking: %#v", hits)
	}
	if _, err = l.Store.DB.Exec("DELETE FROM canvases"); err != nil {
		t.Fatal(err)
	}
	if _, err = l.Reindex(ctx); err != nil {
		t.Fatal(err)
	}
	hits, err = l.UnifiedSearch(ctx, "local memory", local, "", 20)
	if err != nil || len(hits) != 1 || hits[0].CardID != "a" {
		t.Fatal(hits, err)
	}
	start := time.Now()
	for i := 0; i < 20; i++ {
		if _, err = l.UnifiedSearch(ctx, "trigram", local, "", 20); err != nil {
			t.Fatal(err)
		}
	}
	t.Logf("four-tier query, warm mean across 20 searches: %v", time.Since(start)/20)
}

func TestForkCopiesAssetsMemoryAndAnchoredInk(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	src, d := memoryCanvas(t, l, "from", nil)
	dst, _ := memoryCanvas(t, l, "to", nil)
	parent := "notebooks/" + strings.TrimPrefix(src, "nb:") + "/study-assets/picture"
	if err := os.MkdirAll(filepath.Join(l.Root, parent), 0700); err != nil {
		t.Fatal(err)
	}
	asset := parent + "/photo.png"
	if err := os.WriteFile(filepath.Join(l.Root, asset), []byte("original"), 0600); err != nil {
		t.Fatal(err)
	}
	d.Objects[0].Type = "image"
	d.Objects[0].Path = asset
	d.Strokes = []StudyStroke{{ID: "ink", Anchor: "a", Layer: "main", Tool: "pen", Width: 2, Points: [][3]float64{{20, 30, .6}}}}
	d, err := l.CanvasDocument(ctx, src, &d)
	if err != nil {
		t.Fatal(err)
	}
	if _, err = l.CanvasMemory(ctx, src, nil, "a", json.RawMessage(`{"summary":"source memory"}`)); err != nil {
		t.Fatal(err)
	}
	f, err := l.ForkCard(ctx, dst, ForkRequest{SourceCanvasID: src, SourceCardID: "a", X: 45, Y: 60})
	if err != nil {
		t.Fatal(err)
	}
	if f.Card.ID == "a" || f.Card.Origin.CanvasID != src || f.Card.Origin.Revision != d.Revision || f.Card.X != 45 || !strings.HasPrefix(f.Card.Path, "notebooks/"+strings.TrimPrefix(dst, "nb:")+"/study-assets/") {
		t.Fatal(f)
	}
	if err = os.WriteFile(filepath.Join(l.Root, f.Card.Path), []byte("changed"), 0600); err != nil {
		t.Fatal(err)
	}
	b, _ := os.ReadFile(filepath.Join(l.Root, asset))
	if !bytes.Equal(b, []byte("original")) {
		t.Fatal("linked asset")
	}
	m, _ := l.CanvasMemory(ctx, dst, nil, "", nil)
	if m.Cards[f.Card.ID].Summary != "source memory" {
		t.Fatal(m)
	}
	if _, err = l.CanvasMemory(ctx, dst, nil, f.Card.ID, json.RawMessage(`{"summary":"fork only"}`)); err != nil {
		t.Fatal(err)
	}
	source, _ := l.CanvasMemory(ctx, src, nil, "", nil)
	if source.Cards["a"].Summary != "source memory" {
		t.Fatal("linked memory")
	}
	cur, _ := l.CanvasDocument(ctx, dst, nil)
	if len(cur.Strokes) != 1 || cur.Strokes[0].Anchor != f.Card.ID || cur.Strokes[0].Points[0] != [3]float64{65, 90, .6} {
		t.Fatal(cur.Strokes)
	}
	// An older client knows nothing about the origin but can still save a handwritten edit.
	cur.Objects[len(cur.Objects)-1].Origin = nil
	cur, err = l.CanvasDocument(ctx, dst, &cur)
	if err != nil || cur.Objects[len(cur.Objects)-1].Origin == nil {
		t.Fatal(err)
	}
	old, _ := l.CanvasDocument(ctx, src, nil)
	if old.BaseHash != d.BaseHash {
		t.Fatal("modified original")
	}
}

func TestUnifiedParsedCoursewareAndNotes(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	id, _ := memoryCanvas(t, l, "act", []string{"os"})
	lec, e := l.Store.Lecture(ctx, "one")
	if e != nil {
		t.Fatal(e)
	}
	rel := lec.Dir + "/courseware/week.pdf"
	parsed := ParsedDir(rel) + "/full.md"
	if e = os.MkdirAll(filepath.Dir(filepath.Join(l.Root, parsed)), 0700); e != nil {
		t.Fatal(e)
	}
	if e = os.WriteFile(filepath.Join(l.Root, parsed), []byte("资料正文 独特概念"), 0600); e != nil {
		t.Fatal(e)
	}
	meta, _ := json.Marshal(CoursewareMeta{Name: "week.pdf", Parse: &ParseInfo{State: "done", MD: parsed}})
	if e = l.Store.PutAsset(ctx, store.Asset{LectureID: "one", Kind: "courseware", Path: rel, Meta: meta}); e != nil {
		t.Fatal(e)
	}
	if e = l.Store.PutNote(ctx, store.Note{ID: "note-test", CourseID: "os", LectureID: "one", Title: "课堂笔记", Body: "独特概念"}); e != nil {
		t.Fatal(e)
	}
	for _, q := range []string{"独特概念", "概念"} {
		hits, e := l.UnifiedSearch(ctx, q, id, "", 10)
		if e != nil {
			t.Fatal(e)
		}
		kinds := map[string]bool{}
		for _, h := range hits {
			if h.Tier != 3 {
				t.Fatal(h)
			}
			kinds[h.Kind] = true
		}
		if !kinds["note"] || !kinds["courseware"] {
			t.Fatal(hits)
		}
	}
	if e = os.Remove(filepath.Join(l.Root, parsed)); e != nil {
		t.Fatal(e)
	}
	if e = os.Symlink(filepath.Join(l.Root, "study-memory.json"), filepath.Join(l.Root, parsed)); e != nil {
		t.Fatal(e)
	}
	hits, e := l.UnifiedSearch(ctx, "独特概念", id, "", 10)
	if e != nil || len(hits) != 1 || hits[0].Kind != "note" {
		t.Fatal(hits, e)
	}
}

func TestSearchRetainsReadableCardsWithDamagedMemory(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	id, doc := memoryCanvas(t, l, "first notebook", nil)
	other, _ := memoryCanvas(t, l, "second notebook", nil)
	if _, err := l.CanvasMemory(ctx, id, nil, "a", json.RawMessage(`{"summary":"verifiedmemory"}`)); err != nil {
		t.Fatal(err)
	}
	file := filepath.Join(l.Root, "notebooks", strings.TrimPrefix(id, "nb:"), "study-memory.json")
	original, err := os.ReadFile(file)
	if err != nil {
		t.Fatal(err)
	}
	damaged := []byte(`{"cards":{"a":{"summary":"unverifiedsummary"}},"schema_version":"bad"}`)
	if err := os.WriteFile(file, damaged, 0600); err != nil {
		t.Fatal(err)
	}
	checkHits := func(query string, want ...string) {
		t.Helper()
		hits, err := l.UnifiedSearch(ctx, query, "", "", 20)
		if err != nil || len(hits) != len(want) {
			t.Fatalf("%q: %+v, %v", query, hits, err)
		}
		found := map[string]bool{}
		for _, hit := range hits {
			if hit.Kind == "card" && hit.CardID == "a" {
				found[hit.CanvasID] = true
			}
		}
		for _, id := range want {
			if !found[id] {
				t.Fatalf("%q: missing %s in %+v", query, id, hits)
			}
		}
	}
	if _, err := l.Reindex(ctx); err != nil {
		t.Fatal(err)
	}
	checkHits("trigram", id, other)
	checkHits("unverifiedsummary")
	checkHits("verifiedmemory")
	doc.Objects[0].Text = "editedbody"
	if _, err := l.CanvasDocument(ctx, id, &doc); err != nil {
		t.Fatal(err)
	}
	checkHits("editedbody", id)
	checkHits("trigram", other)
	if _, err := l.CanvasMemory(ctx, id, nil, "", nil); err == nil {
		t.Fatal("damaged memory was returned as valid")
	}
	if actual, err := os.ReadFile(file); err != nil || !bytes.Equal(actual, damaged) {
		t.Fatalf("damaged memory changed: %q, %v", actual, err)
	}
	if err := os.WriteFile(file, original, 0600); err != nil {
		t.Fatal(err)
	}
	if _, err := l.Reindex(ctx); err != nil {
		t.Fatal(err)
	}
	checkHits("verifiedmemory", id)
	checkHits("editedbody", id)
}
