package library

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
)

func TestCanvasFolderOriginalSurvivesPlacementRenameAndCardRemoval(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	n, err := l.CreateCanvas(ctx, "未命名画布", nil, "")
	if err != nil {
		t.Fatal(err)
	}
	d, err := l.CanvasDocument(ctx, n.ID, nil)
	if err != nil {
		t.Fatal(err)
	}
	for _, rel := range []string{"week 1", "week 1/lab"} {
		if _, err := l.CreateMaterialDirectory(ctx, n.ID, rel); err != nil {
			t.Fatal(err)
		}
	}
	data := []byte{0, 0x7f, 0xfa, 0x0a}
	rel := "week 1/lab/example.bin"
	file, err := l.UploadFolderMaterial(ctx, n.ID, rel, bytes.NewReader(data))
	if err != nil || file.Size != int64(len(data)) {
		t.Fatalf("%+v %v", file, err)
	}
	view, err := l.CanvasFolder(ctx, n.ID, "week 1/lab")
	if err != nil || len(view.Items) != 1 || view.Items[0] != file || view.Owner != n.ID {
		t.Fatalf("%+v %v", view, err)
	}
	if err = l.DiscardEmptyCanvas(ctx, n.ID); !errors.Is(err, ErrStudyConflict) {
		t.Fatalf("discarded folder: %v", err)
	}
	after, err := l.CanvasDocument(ctx, n.ID, nil)
	if err != nil || after.Revision != d.Revision || len(after.Objects) != 0 {
		t.Fatalf("upload changed canvas: %v", err)
	}
	imported, err := l.PlaceFolderMaterial(ctx, n.ID, rel)
	if err != nil {
		t.Fatal(err)
	}
	after.Objects = append(after.Objects, imported.Objects...)
	after, err = l.CanvasDocument(ctx, n.ID, &after)
	if err != nil {
		t.Fatal(err)
	}
	if _, err = l.MoveFolderMaterial(ctx, n.ID, "week 1", "renamed"); err != nil {
		t.Fatal(err)
	}
	original, err := l.CanvasCardOriginal(ctx, n.ID, after.Objects[0].ID)
	if err != nil || original.Size != int64(len(data)) {
		t.Fatalf("%+v %v", original, err)
	}
	after.Objects = nil
	if _, err = l.CanvasDocument(ctx, n.ID, &after); err != nil {
		t.Fatal(err)
	}
	r, err := l.OpenFolderMaterial(ctx, n.ID, "renamed/lab/example.bin")
	if err != nil {
		t.Fatal(err)
	}
	defer r.Close()
	got, err := io.ReadAll(r)
	if err != nil || !bytes.Equal(got, data) {
		t.Fatalf("lost original: %x %v", got, err)
	}
}

func TestCanvasFolderRefusesPeersSymlinksAndConcurrentReplacement(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	n, err := l.CreateCanvas(ctx, "folder", nil, "")
	if err != nil {
		t.Fatal(err)
	}
	if _, err = l.CanvasFolder(ctx, n.ID, ""); err != nil {
		t.Fatal(err)
	}
	for _, bad := range []string{"/root", "../peer", "memo/../../peer", "A//B", "a/./b", "private/.state", "file.", "x:NUL", "A\\b", "CON.txt", "COM¹.pdf", "file\x00"} {
		if _, err = l.UploadFolderMaterial(ctx, n.ID, bad, strings.NewReader("unexpected")); !errors.Is(err, ErrStudyInvalid) {
			t.Fatalf("%q returned %v", bad, err)
		}
	}
	peer := t.TempDir()
	if err = os.WriteFile(filepath.Join(peer, "visible"), []byte("peer"), 0600); err != nil {
		t.Fatal(err)
	}
	public := filepath.Join(l.Root, "notebooks", strings.TrimPrefix(n.ID, "nb:"), "materials")
	if err = os.Symlink(peer, filepath.Join(public, "alias")); err == nil {
		if _, err = l.OpenFolderMaterial(ctx, n.ID, "alias/visible"); !errors.Is(err, ErrStudyInvalid) {
			t.Fatalf("followed linked directory: %v", err)
		}
		if _, err = l.CreateMaterialDirectory(ctx, n.ID, "alias/subdir"); !errors.Is(err, ErrStudyInvalid) {
			t.Fatalf("created outside folder: %v", err)
		}
	} else if !errors.Is(err, os.ErrPermission) {
		t.Fatal(err)
	}
	var wg sync.WaitGroup
	results := make(chan error, 8)
	for i := 0; i < 8; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			_, err := l.UploadFolderMaterial(ctx, n.ID, "same", strings.NewReader("winner"))
			results <- err
		}()
	}
	wg.Wait()
	close(results)
	winners := 0
	for err := range results {
		if err == nil {
			winners++
		} else if !errors.Is(err, ErrStudyConflict) {
			t.Fatal(err)
		}
	}
	if winners != 1 {
		t.Fatalf("%d uploads replaced one another", winners)
	}
	if _, err = l.UploadFolderMaterial(ctx, n.ID, "second", strings.NewReader("keep")); err != nil {
		t.Fatal(err)
	}
	if _, err = l.MoveFolderMaterial(ctx, n.ID, "second", "same"); !errors.Is(err, ErrStudyConflict) {
		t.Fatalf("overwrote destination: %v", err)
	}
	if b, err := os.ReadFile(filepath.Join(public, "second")); err != nil || string(b) != "keep" {
		t.Fatalf("lost source: %q, %v", b, err)
	}
	list, err := l.CanvasFolder(ctx, n.ID, "")
	if err != nil || len(list.Items) != 2 {
		t.Fatalf("leaked hidden or linked entry: %+v, %v", list, err)
	}
}

func TestCourseMainAndTabsShareOnlyMaterials(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	home, err := l.CourseCanvasHome(ctx, "os")
	if err != nil {
		t.Fatal(err)
	}
	again, err := l.CourseCanvasHome(ctx, "os")
	if err != nil || again != home {
		t.Fatalf("changed home %+v %v", again, err)
	}
	tab, err := l.CreateCanvasTab(ctx, home.ID, "midterm")
	if err != nil {
		t.Fatal(err)
	}
	lecture, err := l.Store.Lecture(ctx, "one")
	if err != nil {
		t.Fatal(err)
	}
	original := lecture.Dir + "/video.mp4"
	if err := os.WriteFile(l.Abs(original), []byte("original lecture recording"), 0600); err != nil {
		t.Fatal(err)
	}
	for _, id := range []string{home.ID, tab.ID} {
		items, err := l.CanvasMaterials(ctx, id)
		if err != nil {
			t.Fatal(err)
		}
		found := false
		for _, file := range items {
			if file.CanvasID != "" || file.CourseID != "os" {
				t.Fatal("foreign or internal entry", file)
			}
			if file.Path == original && file.LectureID == "one" {
				found = true
			}
		}
		if !found {
			t.Fatalf("original recording missing from %s", id)
		}
		placed, err := l.ImportCanvasMaterial(ctx, id, original)
		if err != nil || len(placed.Objects) != 1 {
			t.Fatalf("placing original recording: %+v %v", placed, err)
		}
		card := placed.Objects[0]
		if card.Type != "video" || card.OriginalPath != original || card.SourceLectureID != "one" {
			t.Fatalf("recording lost its original lecture: %+v", card)
		}
	}
	unbound, err := l.CreateCanvas(ctx, "Unbound", nil, "")
	if err != nil {
		t.Fatal(err)
	}
	items, err := l.CanvasMaterials(ctx, unbound.ID)
	if err != nil || items == nil || len(items) != 0 {
		t.Fatal("unbound canvas offered course files", items, err)
	}
	if _, err := l.ImportCanvasMaterial(ctx, unbound.ID, original); !errors.Is(err, ErrStudyInvalid) {
		t.Fatalf("unbound canvas imported course recording: %v", err)
	}
	after, err := os.ReadFile(l.Abs(original))
	if err != nil || string(after) != "original lecture recording" {
		t.Fatalf("material lookup changed recording: %v", err)
	}
	other, err := l.CreateCanvasTab(ctx, tab.ID, "final")
	if err != nil {
		t.Fatal(err)
	}
	tabs, err := l.CanvasTabs(ctx, other.ID)
	if err != nil || tabs.Owner != home.ID || len(tabs.Tabs) != 3 || tabs.Tabs[0] != home {
		t.Fatalf("%+v %v", tabs, err)
	}
	root, err := l.CanvasFolder(ctx, tab.ID, "")
	if err != nil || len(root.Items) != 3 || root.Owner != home.ID || !strings.HasPrefix(root.LibraryDir, "courses/") {
		t.Fatalf("%+v %v", root, err)
	}
	if _, err = l.UploadFolderMaterial(ctx, tab.ID, "课件/syllabus.txt", strings.NewReader("Summary of memory systems")); err != nil {
		t.Fatal(err)
	}
	hits, err := l.SearchCanvasFolder(ctx, home.ID, "", "MEMORY")
	if err != nil || len(hits.Items) != 1 || hits.Items[0].Path != "课件/syllabus.txt" {
		t.Fatalf("%+v %v", hits, err)
	}
	main, err := l.CanvasDocument(ctx, home.ID, nil)
	if err != nil {
		t.Fatal(err)
	}
	board, err := l.CanvasDocument(ctx, tab.ID, nil)
	if err != nil {
		t.Fatal(err)
	}
	board.Strokes = []StudyStroke{{ID: "pencil", Layer: "main", Tool: "pen", Width: 2, Points: [][3]float64{{12.5, 7, .35}}}}
	if _, err = l.CanvasDocument(ctx, tab.ID, &board); err != nil {
		t.Fatal(err)
	}
	still, err := l.CanvasDocument(ctx, home.ID, nil)
	if err != nil || len(still.Strokes) != 0 || still.Revision != main.Revision {
		t.Fatalf("tab wrote to main board: %v", err)
	}
	boards, err := l.ListCanvases(ctx, "", "", 0)
	if err != nil {
		t.Fatal(err)
	}
	for _, c := range boards {
		if c.ID == tab.ID || c.ID == other.ID {
			t.Fatalf("tab leaked into main canvas list: %s", c.ID)
		}
	}
	if _, err = l.MoveFolderMaterial(ctx, home.ID, "课件", "handouts"); err != nil {
		t.Fatal(err)
	}
	view, err := l.CanvasFolder(ctx, tab.ID, "handouts")
	if err != nil || len(view.Items) != 1 {
		t.Fatalf("stale drawer %+v %v", view, err)
	}
	// The folder binding is separate from notebook.json, and authenticates its parent by ID.
	rel := filepath.Join(l.Root, "notebooks", strings.TrimPrefix(tab.ID, "nb:"), "canvas-folder.json")
	if err = os.WriteFile(rel, []byte(`{"parent":"nb:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","nonce":"00000000000000000000000000000000"}`), 0600); err != nil {
		t.Fatal(err)
	}
	if _, err = l.CanvasFolder(ctx, tab.ID, ""); !errors.Is(err, ErrStudyInvalid) {
		t.Fatalf("accepted forged parent %v", err)
	}
}

func TestDeleteCanvasProtectsPagesAndOriginals(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	n, err := l.CreateCanvas(ctx, "未命名画布", nil, "")
	if err != nil {
		t.Fatal(err)
	}
	tab, err := l.CreateCanvasTab(ctx, n.ID, "page")
	if err != nil {
		t.Fatal(err)
	}
	if err := l.DeleteCanvas(ctx, n.ID); !errors.Is(err, ErrStudyConflict) {
		t.Fatalf("orphaned child: %v", err)
	}
	if err := l.DeleteCanvas(ctx, tab.ID); err != nil {
		t.Fatal(err)
	}
	folder, err := l.CanvasFolder(ctx, n.ID, "")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := l.UploadFolderMaterial(ctx, n.ID, "outline.md", strings.NewReader("original")); err != nil {
		t.Fatal(err)
	}
	if err := l.DeleteCanvas(ctx, n.ID); !errors.Is(err, ErrStudyConflict) {
		t.Fatalf("lost material: %v", err)
	}
	if err := os.Remove(filepath.Join(l.Root, folder.LibraryDir, "outline.md")); err != nil {
		t.Fatal(err)
	}
	if err := l.DiscardEmptyCanvas(ctx, n.ID); err != nil {
		t.Fatalf("empty drawer blocked discard: %v", err)
	}
}

func TestFolderVideoSnapshotIsIndependentOfTheMutableOriginal(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	n, err := l.CreateCanvas(ctx, "Video", nil, "")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := l.UploadFolderMaterial(ctx, n.ID, "lecture.mp4", strings.NewReader("frame")); err != nil {
		t.Fatal(err)
	}
	placed, err := l.PlaceFolderMaterial(ctx, n.ID, "lecture.mp4")
	if err != nil {
		t.Fatal(err)
	}
	card := placed.Objects[0]
	if card.Type != "video" || card.Source != card.Path {
		t.Fatalf("%+v", card)
	}
	folder, err := l.CanvasFolder(ctx, n.ID, "")
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(l.Abs(folder.LibraryDir+"/lecture.mp4"), []byte("later"), 0600); err != nil {
		t.Fatal(err)
	}
	data, err := os.ReadFile(l.Abs(card.Source))
	if err != nil || string(data) != "frame" {
		t.Fatalf("snapshot: %q %v", data, err)
	}
}

func TestCourseHomeReopensMaterialsWithRetiredBoards(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := t.Context()
	legacyID := boundNotebookID("course", "os", "")
	dir := filepath.Join(l.Root, "notebooks", legacyID)
	if err := os.MkdirAll(dir, 0700); err != nil {
		t.Fatal(err)
	}
	doc := emptyNotebook()
	doc.Version = 9
	doc.Strokes = []StudyStroke{{ID: "archive", Layer: "main", Tool: "pen", Width: 2, Points: [][3]float64{{60, 80, .52}}}}
	legacy, err := json.Marshal(doc)
	if err != nil {
		t.Fatal(err)
	}
	originals := map[string][]byte{
		filepath.Join(dir, "notebook.json"):      []byte(`{"schema_version":2,"title":"Older course","course_id":"os","pack_ids":["os"],"id":"` + legacyID + `"}`),
		filepath.Join(dir, "canvas-folder.json"): []byte(`{"course":"os"}`),
		filepath.Join(dir, "study-canvas.json"):  legacy,
	}
	lecture, err := l.Store.Lecture(ctx, "one")
	if err != nil {
		t.Fatal(err)
	}
	lectureDir := filepath.Join(l.Root, lecture.Dir)
	originals[filepath.Join(lectureDir, "study-canvas.json")] = legacy
	originals[filepath.Join(lectureDir, "lecture.mp4")] = []byte("original recording")
	originals[filepath.Join(lectureDir, "transcript.srt")] = []byte("1\n00:00:00,000 --> 00:00:01,000\nOriginal transcript\n")
	for path, data := range originals {
		if err := os.WriteFile(path, data, 0600); err != nil {
			t.Fatal(err)
		}
	}
	if target, err := l.CourseReviewTarget(ctx, "os"); err != nil || target != "" {
		t.Fatalf("review offered a retired recording board: %q, %v", target, err)
	}
	if _, err := l.UploadFolderMaterial(ctx, "lec:one", "syllabus.md", strings.NewReader("original syllabus")); err != nil {
		t.Fatal(err)
	}
	home, err := l.CourseCanvasHome(ctx, "os")
	if err != nil || home.ID == "nb:"+legacyID {
		t.Fatalf("course routed to a retired board: %+v, %v", home, err)
	}
	other, _ := reviewFixture(t)
	fresh, err := other.CourseCanvasHome(ctx, "os")
	if err != nil || fresh.ID != home.ID {
		t.Fatalf("offline course identities diverged: %v %v %v", home, fresh, err)
	}
	imported, err := l.PlaceFolderMaterial(ctx, home.ID, "syllabus.md")
	if err != nil || len(imported.Objects) != 1 || imported.Objects[0].Text != "original syllabus" {
		t.Fatalf("course material unavailable: %+v %v", imported, err)
	}
	current, err := l.CanvasDocument(ctx, home.ID, nil)
	if err != nil || current.Version != studyDocumentVersion {
		t.Fatal(current, err)
	}
	current.Objects = append(current.Objects, imported.Objects...)
	if _, err = l.CanvasDocument(ctx, home.ID, &current); err != nil {
		t.Fatal(err)
	}
	child, err := l.CreateCanvasTab(ctx, home.ID, "archived page")
	if err != nil {
		t.Fatal(err)
	}
	page := filepath.Join(l.Root, "notebooks", strings.TrimPrefix(child.ID, "nb:"), "study-canvas.json")
	if err := os.WriteFile(page, legacy, 0600); err != nil {
		t.Fatal(err)
	}
	originals[page] = legacy
	tabs, err := l.CanvasTabs(ctx, home.ID)
	if err != nil || len(tabs.Tabs) != 1 || tabs.Tabs[0] != home {
		t.Fatalf("retired tab offered: %+v %v", tabs, err)
	}
	if target, err := l.CourseReviewTarget(ctx, "os"); err != nil || target != home.ID {
		t.Fatalf("wrong review canvas: %q %v", target, err)
	}
	catalog, err := l.CourseCatalog(ctx, "os")
	if err != nil {
		t.Fatal(err)
	}
	foundHome := false
	for _, entry := range catalog {
		if entry.CanvasID == home.ID {
			foundHome = true
			if _, err := l.ImportCanvasMaterial(ctx, home.ID, entry.Path); !errors.Is(err, ErrStudyInvalid) {
				t.Fatalf("canvas metadata could be placed as a course file: %v", err)
			}
		}
		if entry.CanvasID == "nb:"+legacyID || entry.CanvasID == child.ID {
			t.Fatal("catalog offered retired board", entry)
		}
	}
	if !foundHome {
		t.Fatal("course catalog did not identify its canvas")
	}
	if err := l.DeleteCanvas(ctx, home.ID); !errors.Is(err, ErrStudyConflict) {
		t.Fatal("deletion bypassed a hidden child", err)
	}
	for path, data := range originals {
		got, err := os.ReadFile(path)
		if err != nil || !bytes.Equal(got, data) {
			t.Fatalf("archive modified: %s, %v", filepath.Base(path), err)
		}
	}
	// A collision in the current generation cannot be adopted or overwritten.
	path := filepath.Join(l.Root, "notebooks", strings.TrimPrefix(home.ID, "nb:"), "study-canvas.json")
	if err := os.WriteFile(path, legacy, 0600); err != nil {
		t.Fatal(err)
	}
	if _, err := l.CourseCanvasHome(ctx, "os"); !errors.Is(err, ErrStudyInvalid) {
		t.Fatal("unsupported collision opened", err)
	}
	got, err := os.ReadFile(path)
	if err != nil || !bytes.Equal(got, legacy) {
		t.Fatal("unsupported collision overwritten", err)
	}
}
