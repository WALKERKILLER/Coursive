package library

import (
	"context"
	"encoding/json"
	"errors"
	"os"
	"strings"
	"testing"
)

func TestCanvasListPatchAndDelete(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	list := func() []CanvasSummary {
		t.Helper()
		v, e := l.ListCanvases(ctx, "", "", 0)
		if e != nil {
			t.Fatal(e)
		}
		return v
	}
	if v := list(); len(v) != 0 {
		t.Fatal("lecture without a saved canvas listed", v)
	}
	nb, e := l.CreateCanvas(ctx, "", []string{"os"})
	if e != nil || nb.Kind != "notebook" || nb.Title != UntitledCanvas || len(nb.PackIDs) != 1 || nb.PackIDs[0] != "os" || !strings.HasPrefix(nb.ID, "nb:") {
		t.Fatal(e, nb)
	}
	if _, e = l.CreateCanvas(ctx, "x", []string{"missing"}); !errors.Is(e, ErrStudyInvalid) {
		t.Fatal(e)
	}
	d, e := l.StudyCanvas(ctx, "one")
	if e != nil {
		t.Fatal(e)
	}
	d.Objects = append(d.Objects, StudyObject{ID: "c", Type: "text", Layer: "main", Text: "卡片", X: 1, Y: 1, W: 200, H: 100})
	if _, e = l.SaveStudyCanvas(ctx, "one", d); e != nil {
		t.Fatal(e)
	}
	if v := list(); len(v) != 2 {
		t.Fatal(v)
	}
	title, pinned := "复习", true
	lec, e := l.PatchCanvas(ctx, "lec:one", CanvasPatch{Title: &title, Pinned: &pinned})
	if e != nil || lec.Title != "复习" || !lec.Pinned || lec.CardCount == 0 {
		t.Fatal(e, lec)
	}
	if v := list(); v[0].ID != "lec:one" {
		t.Fatal("pinned canvas not first", v)
	}
	if _, e = l.PatchCanvas(ctx, "lec:one", CanvasPatch{PackIDs: &[]string{}}); !errors.Is(e, ErrStudyInvalid) {
		t.Fatal(e)
	}

	// Fields this version does not know survive a patch.
	raw := strings.TrimPrefix(nb.ID, "nb:")
	rel := "notebooks/" + raw + "/notebook.json"
	b, e := os.ReadFile(l.Abs(rel))
	if e != nil {
		t.Fatal(e)
	}
	fields := map[string]any{}
	if e = json.Unmarshal(b, &fields); e != nil {
		t.Fatal(e)
	}
	fields["future"] = "kept"
	if b, e = json.Marshal(fields); e != nil {
		t.Fatal(e)
	}
	if e = os.WriteFile(l.Abs(rel), b, 0o600); e != nil {
		t.Fatal(e)
	}
	opened := int64(1)
	got, e := l.PatchCanvas(ctx, nb.ID, CanvasPatch{Pinned: &pinned, LastOpenedAt: &opened})
	if e != nil || !got.Pinned || got.LastOpenedAt == 0 {
		t.Fatal(e, got)
	}
	if b, _ = os.ReadFile(l.Abs(rel)); !strings.Contains(string(b), `"future":"kept"`) {
		t.Fatal(string(b))
	}
	if v := list(); v[0].ID != nb.ID {
		t.Fatal("recently opened pinned canvas not first", v)
	}

	if e = l.DeleteCanvas(ctx, "lec:one", true); !errors.Is(e, ErrStudyConflict) {
		t.Fatal(e)
	}
	if e = l.DeleteCanvas(ctx, nb.ID, true); e != nil {
		t.Fatal(e)
	}
	if e = l.DeleteCanvas(ctx, "lec:one", false); e != nil {
		t.Fatal(e)
	}
	if v := list(); len(v) != 0 {
		t.Fatal(v)
	}
	if _, e = l.Store.Lecture(ctx, "one"); e != nil {
		t.Fatal("lecture removed with its canvas", e)
	}
	if _, e = l.CanvasSummaryOf(ctx, "bad"); !errors.Is(e, ErrStudyInvalid) {
		t.Fatal(e)
	}
}

func TestUnifiedSearchRanksCanvasCourseFirst(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	for _, q := range []string{"TLB", "地址"} {
		hits, e := l.UnifiedSearch(ctx, q, "lec:one", "", 0)
		if e != nil || len(hits) == 0 || hits[0].Kind != "transcript" || hits[0].Tier != 3 || hits[0].LectureID != "one" {
			t.Fatal(q, e, hits)
		}
	}
	if hits, e := l.UnifiedSearch(ctx, "  ", "", "", 0); e != nil || len(hits) != 0 {
		t.Fatal(e, hits)
	}
	if _, e := l.UnifiedSearch(ctx, strings.Repeat("a", 1025), "", "", 0); !errors.Is(e, ErrStudyLimit) {
		t.Fatal(e)
	}
}
