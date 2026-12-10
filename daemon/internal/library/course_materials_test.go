package library

import (
	"context"
	"errors"
	"io"
	"os"
	"path"
	"path/filepath"
	"reflect"
	"strings"
	"testing"

	"github.com/walkerkiller/coursive/daemon/internal/store"
)

func TestSchoolDownloadPublicationSurvivesRenameRestartAndTeacherUpdate(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	c, err := l.Store.Course(ctx, "os")
	if err != nil {
		t.Fatal(err)
	}
	lec, err := l.Store.Lecture(ctx, "one")
	if err != nil {
		t.Fatal(err)
	}
	home := "course:" + c.ID
	rel := lec.Dir + "/courseware/exam.pdf"
	if err := os.MkdirAll(filepath.Dir(l.Abs(rel)), 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(l.Abs(rel), []byte("version1"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := l.Store.PutAsset(ctx, store.Asset{Kind: "courseware", Path: rel, LectureID: lec.ID, Bytes: 8}); err != nil {
		t.Fatal(err)
	}
	before, err := l.StudyCanvas(ctx, lec.ID)
	if err != nil {
		t.Fatal(err)
	}
	if err := l.RefreshCourseMaterials(ctx, home); err != nil {
		t.Fatal(err)
	}
	check := func(rel, want string) {
		t.Helper()
		b, err := os.ReadFile(l.Abs(c.Dir + "/materials/" + rel))
		if err != nil || string(b) != want {
			t.Fatalf("%s: %q %v", rel, b, err)
		}
	}
	check("作业与考试/exam.pdf", "version1")
	if _, err = l.MoveFolderMaterial(ctx, home, "作业与考试/exam.pdf", "week-one.pdf"); err != nil {
		t.Fatal(err)
	}
	// Reproduce a process stopping between its exclusive rename and final receipt.
	key := studyHash(strings.TrimPrefix(rel, c.Dir+"/")) + ".json"
	state := l.Abs(c.Dir + "/canvas-material-receipts")
	if err := os.Rename(filepath.Join(state, key), filepath.Join(state, ".pending", key)); err != nil {
		t.Fatal(err)
	}
	if err := l.PublishDownloadedMaterial(ctx, lec.ID, rel, false); err != nil {
		t.Fatal(err)
	}
	files, err := l.CanvasFolder(ctx, home, "作业与考试")
	if err != nil || len(files.Items) != 0 {
		t.Fatalf("restart resurrected moved original: %+v %v", files, err)
	}
	check("week-one.pdf", "version1")
	fi, err := os.Stat(l.Abs(rel))
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(l.Abs(rel), []byte("version2"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.Chtimes(l.Abs(rel), fi.ModTime(), fi.ModTime()); err != nil {
		t.Fatal(err)
	}
	if _, err := l.UploadFolderMaterial(ctx, home, "作业与考试/exam.pdf", strings.NewReader("my notes")); err != nil {
		t.Fatal(err)
	}
	if err := l.PublishDownloadedMaterial(ctx, lec.ID, rel, false); err != nil {
		t.Fatal(err)
	}
	check("作业与考试/exam (2).pdf", "version2")
	check("作业与考试/exam.pdf", "my notes")
	check("week-one.pdf", "version1")
	after, err := l.StudyCanvas(ctx, lec.ID)
	if err != nil || !reflect.DeepEqual(before.Objects, after.Objects) || before.Revision != after.Revision {
		t.Fatalf("download wrote to canvas: %v", err)
	}
	if err := l.PublishPlatformMaterial(ctx, c.ID, path.Join("courses", "peer", "学习平台", "exam.pdf")); err == nil {
		t.Fatal("published another course's file")
	}
}

func TestEmptyNotebookCleanupPreservesFolderOriginal(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	nb, err := l.CreateCanvas(ctx, "", nil)
	if err != nil {
		t.Fatal(err)
	}
	if _, err = l.UploadFolderMaterial(ctx, nb.ID, "receipt", strings.NewReader("original")); err != nil {
		t.Fatal(err)
	}
	if err = l.DeleteCanvas(ctx, nb.ID, true); !errors.Is(err, ErrStudyConflict) {
		t.Fatal(err)
	}
	f, err := l.OpenFolderMaterial(ctx, nb.ID, "receipt")
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	if b, err := io.ReadAll(f); err != nil || string(b) != "original" {
		t.Fatalf("original: %q, %v", b, err)
	}
}
