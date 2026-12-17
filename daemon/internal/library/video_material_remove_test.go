package library

import (
	"encoding/json"
	"os"
	"strings"
	"testing"
)

func publishedVideoCopy(t *testing.T, l *Library, lectureID string) (copyPath, receiptPath string) {
	t.Helper()
	ctx := t.Context()
	lec, err := l.Store.Lecture(ctx, lectureID)
	if err != nil {
		t.Fatal(err)
	}
	course, err := l.Store.Course(ctx, lec.CourseID)
	if err != nil {
		t.Fatal(err)
	}
	inner := strings.TrimPrefix(lec.Dir, course.Dir+"/") + "/" + DownloadedVideoFilename
	key := studyHash(inner)
	receiptPath = course.Dir + "/canvas-material-receipts/" + key + ".json"
	raw, err := os.ReadFile(l.Abs(receiptPath))
	if err != nil {
		t.Fatal(err)
	}
	var receipt materialReceipt
	if err := json.Unmarshal(raw, &receipt); err != nil {
		t.Fatal(err)
	}
	return course.Dir + "/materials/" + receipt.Destination, receiptPath
}

func TestRemovingVideoAlsoRemovesItsPublishedMaterialCopy(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := t.Context()
	fetch, _, _ := serveRangedDownload(t, ctx, "original classroom recording")
	if err := l.DownloadVideo(ctx, "one", LectureVideoMetadata{Stream: "s", DurationS: 1}, fetch); err != nil {
		t.Fatal(err)
	}
	copyPath, receiptPath := publishedVideoCopy(t, l, "one")
	if _, err := os.Stat(l.Abs(copyPath)); err != nil {
		t.Fatal(err)
	}
	freed, err := l.RemoveAsset(ctx, "one", "video")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(l.Abs(copyPath)); !os.IsNotExist(err) {
		t.Fatalf("published video copy kept: %v", err)
	}
	if _, err := os.Stat(l.Abs(receiptPath)); !os.IsNotExist(err) {
		t.Fatalf("publication receipt kept: %v", err)
	}
	if freed < 2*int64(len("original classroom recording")) {
		t.Fatalf("freed %d, want both copies", freed)
	}
}

func TestRemovingVideoLeavesAReplacedMaterialCopyAlone(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := t.Context()
	fetch, _, _ := serveRangedDownload(t, ctx, "original classroom recording")
	if err := l.DownloadVideo(ctx, "one", LectureVideoMetadata{Stream: "s", DurationS: 1}, fetch); err != nil {
		t.Fatal(err)
	}
	copyPath, _ := publishedVideoCopy(t, l, "one")
	if err := os.WriteFile(l.Abs(copyPath), []byte("the learner replaced this file"), 0o600); err != nil {
		t.Fatal(err)
	}
	if _, err := l.RemoveAsset(ctx, "one", "video"); err != nil {
		t.Fatal(err)
	}
	if b, err := os.ReadFile(l.Abs(copyPath)); err != nil || string(b) != "the learner replaced this file" {
		t.Fatalf("replaced copy changed: %q, %v", b, err)
	}
}
