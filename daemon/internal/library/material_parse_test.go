package library

import (
	"context"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"sync/atomic"
	"testing"

	"github.com/walkerkiller/coursive/daemon/internal/mineru"
)

type fixtureParser struct{ count atomic.Int32 }

func (*fixtureParser) Status() mineru.Status { return mineru.Status{Mode: "fixture", MaxBytes: 1024} }
func (p *fixtureParser) Parse(ctx context.Context, source, out string, progress mineru.Progress) (int, string, error) {
	p.count.Add(1)
	b, err := os.ReadFile(source)
	if err != nil {
		return 0, "", err
	}
	if err = os.MkdirAll(filepath.Join(out, "images"), 0700); err != nil {
		return 0, "", err
	}
	if err = os.WriteFile(filepath.Join(out, "images", "fig.png"), []byte("fixture"), 0600); err != nil {
		return 0, "", err
	}
	return 1, "fixture", os.WriteFile(filepath.Join(out, "full.md"), append([]byte("Prepared "), b...), 0600)
}

func TestFolderPDFPreparationIsExplicitSharedAndRebuildable(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := t.Context()
	n, err := l.CreateCanvas(ctx, "paper", nil, "")
	if err != nil {
		t.Fatal(err)
	}
	tab, err := l.CreateCanvasTab(ctx, n.ID, "Review")
	if err != nil {
		t.Fatal(err)
	}
	_, err = l.UploadFolderMaterial(ctx, n.ID, "paper.pdf", strings.NewReader("equations"))
	if err != nil {
		t.Fatal(err)
	}
	if _, err = os.Stat(l.Abs("notebooks/" + strings.TrimPrefix(n.ID, "nb:") + "/.coursive/mineru")); !errors.Is(err, os.ErrNotExist) {
		t.Fatal("eager parse", err)
	}
	parser := new(fixtureParser)
	var wg sync.WaitGroup
	results := make(chan ParseInfo, 2)
	for _, id := range []string{tab.ID, n.ID} {
		wg.Add(1)
		go func() {
			defer wg.Done()
			info, err := l.PrepareFolderPDF(ctx, id, "paper.pdf", parser)
			if err != nil {
				t.Error(err)
				return
			}
			results <- info
		}()
	}
	wg.Wait()
	close(results)
	var md string
	for result := range results {
		if md != "" && md != result.MD {
			t.Fatal("tabs use distinct caches")
		}
		md = result.MD
	}
	if parser.count.Load() != 1 || !strings.Contains(md, "/.coursive/mineru/") {
		t.Fatalf("count=%d, path=%q", parser.count.Load(), md)
	}
	f, derived, err := l.OpenDerivedMaterial(md)
	if err != nil || !derived {
		t.Fatal(err)
	}
	f.Close()
	if _, _, err := l.OpenDerivedMaterial(strings.TrimSuffix(md, "full.md") + "parse.json"); !errors.Is(err, ErrStudyInvalid) {
		t.Fatal("exposed cache receipts")
	}
	if err = os.Remove(l.Abs(md)); err != nil {
		t.Fatal(err)
	}
	if _, err = l.PrepareFolderPDF(ctx, tab.ID, "paper.pdf", parser); err != nil {
		t.Fatal(err)
	}
	if parser.count.Load() != 2 {
		t.Fatal("missing cache was not rebuilt")
	}
	_, err = l.MoveFolderMaterial(ctx, tab.ID, "paper.pdf", "review.pdf")
	if err != nil {
		t.Fatal(err)
	}
	if _, err = l.PrepareFolderPDF(ctx, n.ID, "review.pdf", parser); err != nil || parser.count.Load() != 2 {
		t.Fatal("rename triggered remote parse", err)
	}
}

func TestArchivedCoursewareKeepsItsExactPreparedPath(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := t.Context()
	a, err := l.ImportCourseware(ctx, "one", "archived.pdf", strings.NewReader("original"), 512)
	if err != nil {
		t.Fatal(err)
	}
	old := a.Path + ".parsed/full.md"
	if err = os.MkdirAll(filepath.Dir(l.Abs(old)), 0700); err != nil {
		t.Fatal(err)
	}
	if err = os.WriteFile(l.Abs(old), []byte("old equation"), 0600); err != nil {
		t.Fatal(err)
	}
	if err = l.SetParse(ctx, a, &ParseInfo{State: "done", MD: old}); err != nil {
		t.Fatal(err)
	}
	src, err := l.ReadCanvasSource(ctx, "lec:one", StudySourceRead{Source: StudyCourseSource{Path: a.Path}})
	if err != nil || src.Text != "old equation" {
		t.Fatalf("%+v: %v", src, err)
	}
	next, err := l.PrepareCourseware(ctx, a, new(fixtureParser), nil)
	if err != nil || !ownedParsePath(a.Path, next.MD) {
		t.Fatal(next, err)
	}
	if b, err := os.ReadFile(l.Abs(old)); err != nil || string(b) != "old equation" {
		t.Fatal("lost older edition", err)
	}
}
