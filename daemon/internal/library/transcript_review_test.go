package library

import (
	"context"
	"errors"
	"os"
	"path/filepath"
	"reflect"
	"testing"

	"github.com/walkerkiller/coursive/daemon/internal/store"
)

func reviewFixture(t *testing.T) (*Library, []store.Segment) {
	t.Helper()
	root := t.TempDir()
	st, e := store.Open(filepath.Join(root, "library.db"))
	if e != nil {
		t.Fatal(e)
	}
	t.Cleanup(func() { st.Close() })
	ctx := context.Background()
	if e = st.UpsertCourse(ctx, store.Course{ID: "os", Title: "操作系统"}); e != nil {
		t.Fatal(e)
	}
	if e = st.UpsertLectures(ctx, []store.Lecture{{ID: "one", CourseID: "os", Title: "第一节"}}); e != nil {
		t.Fatal(e)
	}
	lib, e := Open(root, st)
	if e != nil {
		t.Fatal(e)
	}
	_, _, _, e = lib.EnsureLecture(ctx, "one")
	if e != nil {
		t.Fatal(e)
	}
	segs := []store.Segment{{Idx: 0, StartMs: 1000, EndMs: 4000, Text: "页表缓冲保存最近的地址翻译。"}, {Idx: 1, StartMs: 4000, EndMs: 7000, Text: "TLB 用于缓存地址转换。"}}
	if e = lib.SaveTranscript(ctx, "one", segs, "local"); e != nil {
		t.Fatal(e)
	}
	return lib, segs
}
func TestTranscriptArchiveReadsOriginalsWithoutWriting(t *testing.T) {
	lib, segs := reviewFixture(t)
	ctx := t.Context()
	lec, err := lib.Store.Lecture(ctx, "one")
	if err != nil {
		t.Fatal(err)
	}
	dir := lib.Abs(lec.Dir)
	sidecar := filepath.Join(dir, "transcript-review.json")
	empty, err := lib.TranscriptReview(ctx, "one")
	if err != nil || empty.State != "none" {
		t.Fatal(empty, err)
	}
	if _, err := os.Stat(sidecar); !errors.Is(err, os.ErrNotExist) {
		t.Fatalf("reading an empty archive created a file: %v", err)
	}
	// This checkpoint was saved by the retired reviewer before it stopped.
	raw := []byte(`{"run_id":"a","fingerprint":"` + TranscriptFingerprint(segs) + `","state":"running","suggestions":[{"id":"s","segment":0,"original":"页表缓冲","guess":"快表","dismissed":true}]}`)
	if err := os.WriteFile(sidecar, raw, 0600); err != nil {
		t.Fatal(err)
	}
	originals := map[string][]byte{}
	for _, file := range []string{"transcript.srt", "transcript.md", "transcript-review.json"} {
		before, err := os.ReadFile(filepath.Join(dir, file))
		if err != nil {
			t.Fatal(err)
		}
		originals[file] = before
	}
	reloaded, err := Open(lib.Root, lib.Store)
	if err != nil {
		t.Fatal(err)
	}
	got, err := reloaded.TranscriptReview(ctx, "one")
	if err != nil || got.State != "interrupted" || got.Stale || len(got.Suggestions) != 1 || !got.Suggestions[0].Dismissed || got.Suggestions[0].Guess != "快表" {
		t.Fatal(got, err)
	}
	actual, err := lib.Store.Segments(ctx, "one", 0, 0)
	if err != nil || !reflect.DeepEqual(actual, segs) {
		t.Fatal("raw segments changed", err)
	}
	hits, err := lib.Store.Search(ctx, "页表缓冲", "os", 10)
	if err != nil || len(hits) == 0 {
		t.Fatal("raw search unavailable", err)
	}
	for file, before := range originals {
		after, err := os.ReadFile(filepath.Join(dir, file))
		if err != nil || string(after) != string(before) {
			t.Fatalf("%s changed: %v", file, err)
		}
	}
	segs[0].Text = "新转写内容"
	if err := lib.SaveTranscript(ctx, "one", segs, "local"); err != nil {
		t.Fatal(err)
	}
	got, err = lib.TranscriptReview(ctx, "one")
	if err != nil || !got.Stale {
		t.Fatal("archive matched a different transcript", got, err)
	}
	after, err := os.ReadFile(sidecar)
	if err != nil || string(after) != string(raw) {
		t.Fatalf("historical checkpoint changed: %v", err)
	}
	if err := os.Rename(sidecar, sidecar+".original"); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(sidecar+".original", sidecar); err != nil {
		t.Fatal(err)
	}
	if _, err := lib.TranscriptReview(ctx, "one"); !errors.Is(err, ErrStudyInvalid) {
		t.Fatal("sidecar symlink followed", err)
	}
}
