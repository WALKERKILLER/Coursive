package lms

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/events"
	"github.com/walkerkiller/coursive/daemon/internal/sources"
)

type fakePlatform struct {
	mu          sync.Mutex
	courses     []sources.LMSCourse
	as          map[string][]sources.Assignment
	anns        []sources.Announcement
	files       map[string][]sources.File
	fail        error
	courseReads int
}

func (f *fakePlatform) LMSCourses(context.Context) ([]sources.LMSCourse, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.courseReads++
	return f.courses, f.fail
}

func (f *fakePlatform) Assignments(_ context.Context, c string) ([]sources.Assignment, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.as[c], nil
}

func (f *fakePlatform) Announcements(context.Context, []string, time.Time) ([]sources.Announcement, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.anns, nil
}

func (f *fakePlatform) LMSFiles(_ context.Context, c string) ([]sources.File, error) {
	return f.files[c], nil
}

func (f *fakePlatform) LMSFileAddress(_ context.Context, fl sources.File) (sources.Address, error) {
	return sources.Address{URL: "https://files.example/" + fl.ID}, nil
}

type pausedPlatform struct {
	*fakePlatform
	started chan struct{}
	resume  chan struct{}
}

func (p *pausedPlatform) LMSCourses(ctx context.Context) ([]sources.LMSCourse, error) {
	close(p.started)
	select {
	case <-p.resume:
		return p.fakePlatform.LMSCourses(ctx)
	case <-ctx.Done():
		return nil, ctx.Err()
	}
}

func at(d time.Duration) *time.Time { t := time.Now().Add(d); return &t }

func newService(t *testing.T, p *fakePlatform) (*Service, *[]events.Notification) {
	var got []events.Notification
	s := &Service{
		Path:    filepath.Join(t.TempDir(), "lms.json"),
		Sources: func() []Source { return []Source{{ID: "demo", Title: "Demo", Platform: p}} },
		Notify:  func(it events.Notification) bool { got = append(got, it); return true },
	}
	return s, &got
}

func demo() *fakePlatform {
	pts := 10.0
	return &fakePlatform{
		courses: []sources.LMSCourse{{ID: "c1", Title: "线性代数（2026春）"}, {ID: "c2", Title: "Physics"}},
		as: map[string][]sources.Assignment{
			"c1": {{ID: "a1", Title: "习题一", DueAt: at(3 * time.Hour), Points: &pts}, {ID: "a2", Title: "习题二", DueAt: at(72 * time.Hour)}},
			"c2": {{ID: "a3", Title: "Lab", DueAt: at(-time.Hour), Submitted: true}},
		},
		anns:  []sources.Announcement{{ID: "n1", Course: "c1", Title: "调课", HTML: "<p>下周&nbsp;停课</p>"}},
		files: map[string][]sources.File{"c1": {{ID: "f1", Name: "讲义/第1章.pdf", Size: 3}}},
	}
}

func kinds(items []events.Notification) string {
	var k []string
	for _, it := range items {
		k = append(k, it.Kind)
	}
	return strings.Join(k, ",")
}

func TestSyncNotifiesOnlyDueSoonFirst(t *testing.T) {
	p := demo()
	s, got := newService(t, p)
	if err := s.Sync(context.Background()); err != nil {
		t.Fatal(err)
	}
	if kinds(*got) != "assignment_due" || !strings.HasPrefix((*got)[0].ID, "lms:demo:due:a1") {
		t.Fatalf("first sync: %+v", *got)
	}
	*got = nil
	p.mu.Lock()
	p.as["c2"] = append(p.as["c2"], sources.Assignment{ID: "a4", Title: "Report", DueAt: at(200 * time.Hour)})
	p.anns = append(p.anns, sources.Announcement{ID: "n2", Course: "c2", Title: "Exam"})
	p.mu.Unlock()
	if err := s.Sync(context.Background()); err != nil {
		t.Fatal(err)
	}
	if k := kinds(*got); !strings.Contains(k, "assignment_new") || !strings.Contains(k, "announcement") || strings.Contains(k, "assignment_due") {
		t.Fatalf("second sync: %s", k)
	}
	// state survives a restart
	s2 := &Service{Path: s.Path}
	if len(s2.Items()) != 4 {
		t.Fatalf("items after reload: %+v", s2.Items())
	}
}

func TestItemsDoneHide(t *testing.T) {
	s, _ := newService(t, demo())
	s.Sync(context.Background())
	items := s.Items()
	if len(items) != 3 || items[0].ID != "lms:demo:a1" || items[0].Detail != "线性代数（2026春） · 10 分" {
		t.Fatalf("items: %+v", items)
	}
	if !items[2].Done {
		t.Fatal("submitted assignment should be done")
	}
	if err := s.SetDone("lms:demo:a1", true, nil); err != nil || !s.Items()[0].Done {
		t.Fatal("set done", err)
	}
	if err := s.SetDone("lms:demo:a3", false, nil); err != nil || s.Items()[2].Done {
		t.Fatal("undo submitted", err)
	}
	if err := s.Hide("lms:demo:a2"); err != nil || len(s.Items()) != 2 {
		t.Fatal("hide", err)
	}
	if err := s.Unhide("lms:demo:a2"); err != nil || len(s.Items()) != 3 {
		t.Fatal("unhide", err)
	}
	if err := s.SetDone("lms:demo:missing", true, nil); !errors.Is(err, ErrNotFound) {
		t.Fatal("missing", err)
	}
	if !IsItem("lms:demo:a1") || IsItem("todo:1") {
		t.Fatal("IsItem")
	}
}

func TestLinks(t *testing.T) {
	s, _ := newService(t, demo())
	s.Sync(context.Background())
	refs := []Ref{{ID: "L1", Title: "线性代数"}, {ID: "P1", Title: "Physics A"}, {ID: "P2", Title: "Physics B"}}
	if !s.AutoLink(refs) {
		t.Fatal("expected a change")
	}
	if s.LinkedCourse("demo", "c1") != "L1" || s.LinkedCourse("demo", "c2") != "" {
		t.Fatalf("auto links: %q %q", s.LinkedCourse("demo", "c1"), s.LinkedCourse("demo", "c2"))
	}
	if err := s.SetLink("demo", "c2", "P2", false); err != nil {
		t.Fatal(err)
	}
	s.AutoLink(refs)
	if s.LinkedCourse("demo", "c2") != "P2" {
		t.Fatal("manual link overwritten")
	}
	if err := s.SetLink("demo", "c2", "", true); err != nil || s.LinkedCourse("demo", "c2") != "" {
		t.Fatal("auto reset", err)
	}
	if err := s.SetLink("demo", "nope", "P2", false); !errors.Is(err, ErrNotFound) {
		t.Fatal(err)
	}
	if s.Items()[0].CourseID != "L1" {
		t.Fatal("linked item course")
	}
}

func TestStatusDetailAndErrors(t *testing.T) {
	p := demo()
	s, _ := newService(t, p)
	s.Sync(context.Background())
	st := s.Status()
	if len(st) != 1 || !st[0].SignedIn || len(st[0].Courses) != 2 || st[0].Courses[0].Open != 2 || st[0].Courses[0].Total != 2 {
		t.Fatalf("status: %+v", st)
	}
	d, err := s.Detail("demo", "c1")
	if err != nil || len(d.Assignments) != 2 || d.Assignments[0].ID != "a2" || len(d.Announcements) != 1 {
		t.Fatalf("detail: %+v %v", d, err)
	}
	if Plain(d.Announcements[0].HTML, 80) != "下周 停课" {
		t.Fatalf("plain: %q", Plain(d.Announcements[0].HTML, 80))
	}
	p.mu.Lock()
	p.fail = errors.New("boom")
	p.mu.Unlock()
	if err := s.Sync(context.Background()); err == nil {
		t.Fatal("expected error")
	}
	if st := s.Status(); st[0].Error != "boom" || len(st[0].Courses) != 2 {
		t.Fatalf("cached status: %+v", st)
	}
	// signed out: shown from cache
	s.Sources = func() []Source { return nil }
	if st := s.Status(); len(st) != 1 || st[0].SignedIn {
		t.Fatalf("signed out: %+v", st)
	}
	if err := s.Sync(context.Background()); !errors.Is(err, ErrNoSource) {
		t.Fatal(err)
	}
	s.Forget("demo")
	if len(s.Status()) != 0 {
		t.Fatal("forget")
	}
}

func TestStatusDoesNotCacheAnUnsyncedSource(t *testing.T) {
	s, _ := newService(t, demo())
	if st := s.Status(); len(st) != 1 || !st[0].SignedIn || len(st[0].Courses) != 0 {
		t.Fatalf("signed in, before the first refresh: %+v", st)
	}
	s.Sources = nil
	if st := s.Status(); len(st) != 0 {
		t.Fatalf("status created a cached source: %+v", st)
	}
}

func TestCourseDetailReadsTheCachedCourseWithoutEnumeratingSources(t *testing.T) {
	s, _ := newService(t, demo())
	if err := s.Sync(context.Background()); err != nil {
		t.Fatal(err)
	}
	if err := s.SetDone("lms:demo:a1", true, nil); err != nil {
		t.Fatal(err)
	}
	if err := s.SetLink("demo", "c1", "library", false); err != nil {
		t.Fatal(err)
	}
	sourceReads := 0
	s.Sources = func() []Source {
		sourceReads++
		return nil
	}
	d, err := s.Detail("demo", "c1")
	if err != nil || d.Course.LibraryCourse != "library" || !d.Course.Manual || d.Course.Open != 1 ||
		d.Course.Total != 2 || len(d.Assignments) != 2 || d.Assignments[0].ID != "a2" ||
		d.Assignments[1].ID != "a1" || !d.Assignments[1].Done || len(d.Announcements) != 1 {
		t.Fatalf("cached detail: %+v, %v", d, err)
	}
	s.Forget("demo")
	if _, err := s.Detail("demo", "c1"); !errors.Is(err, ErrNotFound) {
		t.Fatalf("forgotten course: %v", err)
	}
	if sourceReads != 0 {
		t.Fatalf("cached detail queried the source registry %d times", sourceReads)
	}
}

func TestCourseDetailDoesNotMixConcurrentRefreshes(t *testing.T) {
	p := demo()
	setVersion := func(version int) {
		label := fmt.Sprint(version)
		p.mu.Lock()
		defer p.mu.Unlock()
		p.courses = []sources.LMSCourse{{ID: "c1", Title: label}}
		p.as["c1"] = []sources.Assignment{{ID: "a1", Title: label}}
	}
	setVersion(0)
	s, _ := newService(t, p)
	ctx := context.Background()
	if err := s.Sync(ctx); err != nil {
		t.Fatal(err)
	}
	result := make(chan error, 1)
	go func() {
		for version := 1; version <= 30; version++ {
			setVersion(version)
			if err := s.Sync(ctx); err != nil {
				result <- err
				return
			}
		}
		result <- nil
	}()
	for range 200 {
		d, err := s.Detail("demo", "c1")
		if err != nil || len(d.Assignments) != 1 || d.Course.Title != d.Assignments[0].Title {
			t.Errorf("detail mixed refresh versions: %+v, %v", d, err)
			break
		}
	}
	if err := <-result; err != nil {
		t.Fatal(err)
	}
}

func TestUnreadableStateSurvivesRefreshAndCanBeRestored(t *testing.T) {
	ctx := context.Background()
	p := demo()
	original, _ := newService(t, p)
	if err := original.Sync(ctx); err != nil {
		t.Fatal(err)
	}
	if err := original.SetDone("lms:demo:a1", true, nil); err != nil {
		t.Fatal(err)
	}
	if err := original.Hide("lms:demo:a2"); err != nil {
		t.Fatal(err)
	}
	if err := original.SetLink("demo", "c1", "library", false); err != nil {
		t.Fatal(err)
	}
	saved, err := os.ReadFile(original.Path)
	if err != nil {
		t.Fatal(err)
	}
	// A v1 snapshot can carry additional attributes from another writer.
	saved = append([]byte("{\n  \"extra\": true,"), saved[1:]...)

	for _, tt := range []struct {
		name, contents string
	}{
		{"truncated", `{"version":1,"sources":{"demo":`},
		{"wrong entry type", `{"version":1,"sources":{"demo":{ "done": [] }}}`},
		{"missing version", `{"sources":{}}`},
		{"missing sources", `{"version":1}`},
		{"null root", `null`},
		{"null source", `{"version":1,"sources":{"demo":null}}`},
		{"future version", `{"version":2,"sources":{}}`},
	} {
		t.Run(tt.name, func(t *testing.T) {
			s, _ := newService(t, p)
			damaged := []byte(tt.contents)
			if err := os.WriteFile(s.Path, damaged, 0600); err != nil {
				t.Fatal(err)
			}
			beforeReads := p.courseReads
			refreshErr := s.Sync(ctx)
			after, err := os.ReadFile(s.Path)
			if err != nil || !bytes.Equal(damaged, after) {
				t.Fatalf("refresh replaced the unreadable state: %v", err)
			}
			if !errors.Is(refreshErr, errStateUnavailable) || p.courseReads != beforeReads {
				t.Fatalf("refresh failed to stop before fetching courses: %v", refreshErr)
			}
			if views := s.Status(); len(views) != 1 || views[0].Error == "" || len(views[0].Courses) != 0 {
				t.Fatalf("unexpected status for unreadable state: %+v", views)
			}
			if err := s.SetDone("lms:demo:a1", false, nil); !errors.Is(err, errStateUnavailable) {
				t.Fatalf("write attempted without a readable state: %v", err)
			}
			if err := os.WriteFile(s.Path, saved, 0600); err != nil {
				t.Fatal(err)
			}
			it, err := s.Item("lms:demo:a1")
			if err != nil || !it.Done || it.CourseID != "library" {
				t.Fatalf("restored overrides unavailable: %+v, %v", it, err)
			}
			if _, err := s.Item("lms:demo:a2"); !errors.Is(err, ErrNotFound) {
				t.Fatalf("restored hidden assignment appeared: %v", err)
			}
			if views := s.Status(); len(views) != 1 || views[0].Error != "" || len(views[0].Courses) != 2 {
				t.Fatalf("status did not recover: %+v", views)
			}
		})
	}
}

func TestForgetInvalidatesAnInFlightRefreshWithoutAffectingAReinstalledSource(t *testing.T) {
	ctx, cancel := context.WithTimeout(t.Context(), 5*time.Second)
	defer cancel()
	seed := demo()
	s, _ := newService(t, seed)
	if err := s.Sync(ctx); err != nil {
		t.Fatal(err)
	}
	old := &pausedPlatform{fakePlatform: demo(), started: make(chan struct{}), resume: make(chan struct{})}
	fresh := &pausedPlatform{fakePlatform: demo(), started: make(chan struct{}), resume: make(chan struct{})}
	fresh.courses[0].Title = "New installation"
	var providers atomic.Value
	providers.Store([]Source{{ID: "demo", Platform: old}})
	s.Sources = func() []Source { return providers.Load().([]Source) }
	notifications := make(chan events.Notification, 8)
	s.Notify = func(it events.Notification) bool { notifications <- it; return true }
	oldDone, freshDone := make(chan error, 1), make(chan error, 1)
	go func() { oldDone <- s.Sync(ctx) }()
	select {
	case <-old.started:
	case <-ctx.Done():
		t.Fatal("old refresh did not start")
	}
	providers.Store([]Source{})
	s.Forget("demo")
	forgotten, err := os.ReadFile(s.Path)
	if err != nil {
		t.Fatal(err)
	}

	providers.Store([]Source{{ID: "demo", Platform: fresh}})
	go func() { freshDone <- s.Sync(ctx) }()
	select {
	case <-fresh.started:
	case err := <-freshDone:
		t.Fatalf("reinstalled source could not start its refresh: %v", err)
	case <-ctx.Done():
		t.Fatal("reinstalled source did not start")
	}
	close(old.resume)
	if err := <-oldDone; err != nil {
		t.Fatal(err)
	}
	if status := s.Status(); len(status) != 1 || !status[0].Syncing || len(status[0].Courses) != 0 || status[0].Error != "" {
		t.Fatalf("old refresh affected the new installation: %+v", status)
	}
	select {
	case got := <-notifications:
		t.Fatalf("old refresh published a notification: %+v", got)
	default:
	}
	if after, err := os.ReadFile(s.Path); err != nil || !bytes.Equal(after, forgotten) {
		t.Fatalf("old refresh rewrote the local snapshot: %v", err)
	}
	close(fresh.resume)
	if err := <-freshDone; err != nil {
		t.Fatal(err)
	}
	reopened := &Service{Path: s.Path}
	detail, err := reopened.Detail("demo", "c1")
	if err != nil || detail.Course.Title != "New installation" {
		t.Fatalf("new installation did not refresh: %+v, %v", detail, err)
	}
}

func TestForgetSkipsARemovedProviderAlreadyQueuedForRefresh(t *testing.T) {
	ctx, cancel := context.WithTimeout(t.Context(), 5*time.Second)
	defer cancel()
	first := &pausedPlatform{fakePlatform: demo(), started: make(chan struct{}), resume: make(chan struct{})}
	removed := demo()
	var providers atomic.Value
	providers.Store([]Source{{ID: "first", Platform: first}, {ID: "removed", Platform: removed}})
	s := &Service{Path: filepath.Join(t.TempDir(), "lms.json"), Sources: func() []Source { return providers.Load().([]Source) }}
	done := make(chan error, 1)
	go func() { done <- s.Sync(ctx) }()
	select {
	case <-first.started:
	case <-ctx.Done():
		t.Fatal("first source did not start")
	}
	providers.Store([]Source{{ID: "first", Platform: first}})
	s.Forget("removed")
	close(first.resume)
	if err := <-done; err != nil {
		t.Fatal(err)
	}
	if removed.courseReads != 0 {
		t.Fatal("queued refresh contacted the removed provider")
	}
	if status := s.Status(); len(status) != 1 || status[0].Source != "first" || len(status[0].Courses) == 0 {
		t.Fatalf("refresh of surviving source: %+v", status)
	}
}

func openDir(t *testing.T, name string) *os.Root {
	t.Helper()
	dir, err := os.OpenRoot(name)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { dir.Close() })
	return dir
}

func TestDownload(t *testing.T) {
	s, _ := newService(t, demo())
	var fetched []string
	s.Fetch = func(_ context.Context, a sources.Address, dest string) error {
		fetched = append(fetched, a.URL)
		return os.WriteFile(dest, []byte("pdf"), 0o644)
	}
	dir := openDir(t, t.TempDir())
	name, err := s.Download(context.Background(), "demo", "c1", "f1", dir)
	if err != nil || name != "讲义_第1章.pdf" {
		t.Fatal(name, err)
	}
	if b, err := dir.ReadFile(name); err != nil || string(b) != "pdf" {
		t.Fatalf("saved %q %v", b, err)
	}
	if _, err := s.Download(context.Background(), "demo", "c1", "f1", dir); err != nil || len(fetched) != 1 {
		t.Fatal("same file fetched again", fetched, err)
	}
	if _, err := s.Download(context.Background(), "demo", "c1", "nope", dir); !errors.Is(err, ErrNotFound) {
		t.Fatal(err)
	}
	if _, err := s.Download(context.Background(), "other", "c1", "f1", dir); !errors.Is(err, ErrNoSource) {
		t.Fatal(err)
	}
}

func TestSafeName(t *testing.T) {
	if SafeName(" ../a:b?.pdf ", "x") != "_a_b_.pdf" || SafeName("..", "x") != "x" {
		t.Fatal(SafeName(" ../a:b?.pdf ", "x"))
	}
}

func TestDownloadContainsPlatformNamesAndPreservesOldVersion(t *testing.T) {
	p := demo()
	s, _ := newService(t, p)
	folder := t.TempDir()
	dir := openDir(t, folder)
	p.files["c1"] = []sources.File{{ID: "../../bad", Name: ".."}}
	s.Fetch = func(context.Context, sources.Address, string) error {
		t.Fatal("invalid path reached downloader")
		return nil
	}
	if _, err := s.Download(t.Context(), "demo", "c1", "../../bad", dir); err == nil {
		t.Fatal("accepted unsafe fallback")
	}
	p.files["c1"] = []sources.File{{ID: "f", Name: "notes", Size: 5}}
	file := filepath.Join(folder, "notes")
	if err := os.WriteFile(file, []byte("old"), 0600); err != nil {
		t.Fatal(err)
	}
	s.Fetch = func(context.Context, sources.Address, string) error { return context.Canceled }
	if _, err := s.Download(t.Context(), "demo", "c1", "f", dir); !errors.Is(err, context.Canceled) {
		t.Fatal(err)
	}
	if b, err := os.ReadFile(file); err != nil || string(b) != "old" {
		t.Fatalf("lost previous version: %q %v", b, err)
	}
	// The engine continues from what it left beside the same path.
	var paths []string
	s.Fetch = func(_ context.Context, _ sources.Address, dest string) error {
		paths = append(paths, dest)
		if len(paths) == 1 {
			return context.DeadlineExceeded
		}
		return os.WriteFile(dest, []byte("newer"), 0600)
	}
	if _, err := s.Download(t.Context(), "demo", "c1", "f", dir); !errors.Is(err, context.DeadlineExceeded) {
		t.Fatal(err)
	}
	if _, err := s.Download(t.Context(), "demo", "c1", "f", dir); err != nil {
		t.Fatal(err)
	}
	if paths[0] != paths[1] || filepath.Dir(paths[0]) != folder {
		t.Fatalf("an interrupted download starts again elsewhere: %v", paths)
	}
	if b, err := os.ReadFile(file); err != nil || string(b) != "newer" {
		t.Fatalf("new version: %q %v", b, err)
	}
	if entries, err := os.ReadDir(folder); err != nil || len(entries) != 1 {
		t.Fatalf("left behind: %v %v", entries, err)
	}
}
