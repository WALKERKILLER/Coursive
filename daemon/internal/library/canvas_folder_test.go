package library

import (
	"bytes"
	"context"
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
	n, err := l.CreateNotebook(ctx, "未命名画布", "")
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
	if err != nil || len(view.Items) != 1 || view.Items[0] != file || view.Owner != "nb:"+n.ID {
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
	n, err := l.CreateNotebook(ctx, "folder", "")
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
	public := filepath.Join(l.Root, "notebooks", n.ID, "materials")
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
	n, err := l.CreateNotebook(ctx, "未命名画布", "")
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
	n, err := l.CreateNotebook(ctx, "Video", "")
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
