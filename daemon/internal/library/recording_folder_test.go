package library

import (
	"io"
	"os"
	"path/filepath"
	"slices"
	"testing"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/courses"
	"github.com/walkerkiller/coursive/daemon/internal/store"
)

const recordingBody = "a classroom recording outside the library"

func recordingFolder(t *testing.T) string {
	t.Helper()
	dir, err := filepath.EvalSymlinks(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	folder := filepath.Join(dir, "Coursive Recordings")
	if err := os.Mkdir(folder, 0o755); err != nil {
		t.Fatal(err)
	}
	return folder
}

func files(t *testing.T, folder string) []string {
	t.Helper()
	var out []string
	filepath.WalkDir(folder, func(p string, d os.DirEntry, err error) error {
		if err == nil && !d.IsDir() {
			rel, _ := filepath.Rel(folder, p)
			out = append(out, filepath.ToSlash(rel))
		}
		return nil
	})
	return out
}

func TestRecordingFolderHoldsNewDownloadsAndRemovesOnlyItsOwnFile(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := t.Context()
	fetch, requests, _ := serveRangedDownload(t, ctx, recordingBody)
	first, second := recordingFolder(t), recordingFolder(t)
	lec, err := l.Store.Lecture(ctx, "one")
	if err != nil {
		t.Fatal(err)
	}
	download := func() error {
		return l.DownloadVideo(ctx, "one", courses.LectureVideoMetadata{Stream: "screen", DurationS: 97}, fetch)
	}

	l.Courses.SetRecordingFolder(first)
	if err := download(); err != nil {
		t.Fatal(err)
	}
	if got := files(t, first); len(got) != 1 || filepath.Ext(got[0]) != ".mp4" {
		t.Fatalf("recording folder = %v", got)
	}
	if _, err := os.Lstat(l.Abs(lec.Dir + "/" + courses.DownloadedVideoFilename)); !os.IsNotExist(err) {
		t.Fatalf("the library also holds the recording: %v", err)
	}
	lec, err = l.Store.Lecture(ctx, "one")
	if err != nil || lec.DurationS != 97 || !slices.Contains(lec.Assets, "video") {
		t.Fatalf("lecture = %+v, %v", lec, err)
	}

	if items, err := l.Store.LocalItems(ctx); err != nil || !slices.ContainsFunc(items, func(it store.LocalItem) bool {
		return it.LectureID == "one" && it.Kind == "video" && it.Bytes == int64(len(recordingBody))
	}) {
		t.Fatalf("the recording cannot be managed with the other downloads: %+v, %v", items, err)
	}

	// A later choice leaves the earlier recording usable and needs no network.
	l.Courses.SetRecordingFolder(second)
	before := requests.Load()
	if err := download(); err != nil || requests.Load() != before || len(files(t, second)) != 0 {
		t.Fatalf("an existing recording was downloaded again: %v", err)
	}
	f, r, err := l.OpenRecording(ctx, "one")
	if err != nil {
		t.Fatal(err)
	}
	b, err := io.ReadAll(f)
	f.Close()
	if err != nil || string(b) != recordingBody || filepath.Dir(filepath.Dir(r.Path)) != first {
		t.Fatalf("recording = %q at %s, %v", b, r.Path, err)
	}
	if freed, err := l.RemoveAsset(ctx, "one", "video"); err != nil || freed != int64(len(recordingBody)) {
		t.Fatalf("removed %d bytes, %v", freed, err)
	}
	if entries, err := os.ReadDir(first); err != nil || len(entries) != 0 {
		t.Fatalf("removal left %v, %v", entries, err)
	}
	if lec, err := l.Store.Lecture(ctx, "one"); err != nil || slices.Contains(lec.Assets, "video") {
		t.Fatalf("removed recording is still listed: %+v, %v", lec, err)
	}
}

func TestRecordingFolderNeverTakesOverTheLearnersFiles(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := t.Context()
	fetch, _, _ := serveRangedDownload(t, ctx, recordingBody)
	folder := recordingFolder(t)
	l.Courses.SetRecordingFolder(folder)
	metadata := courses.LectureVideoMetadata{Stream: "screen"}
	if err := l.DownloadVideo(ctx, "one", metadata, fetch); err != nil {
		t.Fatal(err)
	}
	name := files(t, folder)[0]
	file := filepath.Join(folder, filepath.FromSlash(name))

	// Edited after the download: kept and forgotten.
	if err := os.WriteFile(file, []byte("the learner's own cut"), 0o600); err != nil {
		t.Fatal(err)
	}
	if _, _, err := l.OpenRecording(ctx, "one"); err == nil {
		t.Fatal("a changed file still reads as the recording")
	}
	if _, err := l.RemoveAsset(ctx, "one", "video"); err != nil {
		t.Fatal(err)
	}
	// Same size, later time.
	if err := l.DownloadVideo(ctx, "one", metadata, fetch); err != nil {
		t.Fatal(err)
	}
	_, second, err := l.OpenRecording(ctx, "one")
	if err != nil || second.Path == file {
		t.Fatalf("second download = %s, %v", second.Path, err)
	}
	later := time.Now().Add(time.Hour)
	if err := os.Chtimes(second.Path, later, later); err != nil {
		t.Fatal(err)
	}
	if _, err := l.RemoveAsset(ctx, "one", "video"); err != nil {
		t.Fatal(err)
	}
	for _, kept := range []string{file, second.Path} {
		if _, err := os.Stat(kept); err != nil {
			t.Fatalf("removal deleted the learner's file: %v", err)
		}
	}

	// A file that appears during the transfer keeps its name.
	err = l.DownloadVideo(ctx, "one", metadata, func(dest string, publish func(string) error) error {
		if err := os.WriteFile(dest+".part", []byte("transfer"), 0o600); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(dest, []byte("arrived"), 0o600); err != nil {
			t.Fatal(err)
		}
		if err := publish(dest); err == nil {
			t.Fatal("an unrelated file was registered as the recording")
		}
		return publish(dest + ".part")
	})
	if err == nil {
		t.Fatal("publication replaced an occupied name")
	}
	if err := l.DownloadVideo(ctx, "one", metadata, fetch); err != nil {
		t.Fatal(err)
	}
	if got := files(t, folder); len(got) != 4 {
		t.Fatalf("files after the retry = %v", got)
	}
}

func TestRecordingFolderResumesAndReportsAnAbsentDrive(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := t.Context()
	fetch, _, transfers := serveRangedDownload(t, ctx, recordingBody)
	folder := recordingFolder(t)
	l.Courses.SetRecordingFolder(folder)
	metadata := courses.LectureVideoMetadata{Stream: "screen"}
	err := l.DownloadVideo(ctx, "one", metadata, func(dest string, publish func(string) error) error {
		return fetch(dest, func(ready string) error {
			defer rejectMirrorCommit(t, l.Store.DB, "UPDATE ON lectures")()
			return publish(ready)
		})
	})
	if err == nil {
		t.Fatal("a failed registration reported success")
	}
	if lec, err := l.Store.Lecture(ctx, "one"); err != nil || slices.Contains(lec.Assets, "video") {
		t.Fatalf("unfinished recording is listed: %+v, %v", lec, err)
	}
	if got := files(t, folder); len(got) == 0 || filepath.Ext(got[0]) != ".part" {
		t.Fatalf("a failed registration lost the transfer: %v", got)
	}
	if err := l.DownloadVideo(ctx, "one", metadata, fetch); err != nil || transfers.Load() == 0 {
		t.Fatal(err)
	}
	if got := files(t, folder); len(got) != 1 {
		t.Fatalf("files after the retry = %v", got)
	}

	away := folder + " away"
	if err := os.Rename(folder, away); err != nil {
		t.Fatal(err)
	}
	if _, err := l.RemoveAsset(ctx, "one", "video"); err == nil {
		t.Fatal("removal forgot a recording on an absent drive")
	}
	if err := l.DownloadVideo(ctx, "two", metadata, fetch); err == nil {
		t.Fatal("a download started without its folder")
	}
	if _, err := os.Lstat(folder); !os.IsNotExist(err) {
		t.Fatalf("the absent folder was created: %v", err)
	}
	if err := os.Rename(away, folder); err != nil {
		t.Fatal(err)
	}
	if f, _, err := l.OpenRecording(ctx, "one"); err != nil {
		t.Fatal(err)
	} else {
		f.Close()
	}
}
