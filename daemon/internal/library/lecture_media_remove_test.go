package library

import (
	"bytes"
	"os"
	"path"
	"testing"

	"github.com/walkerkiller/coursive/daemon/internal/store"
)

func TestLectureMediaRemovalRollsBackRejectedCommit(t *testing.T) {
	for _, tc := range []struct {
		name, kind      string
		missingManifest bool
	}{
		{name: "video", kind: "video"},
		{name: "slides", kind: "slides"},
		{name: "first manifest", kind: "video", missingManifest: true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			kind := tc.kind
			l, _ := reviewFixture(t)
			ctx := t.Context()
			lec, err := l.Store.Lecture(ctx, "one")
			if err != nil {
				t.Fatal(err)
			}
			rel := lec.Dir + "/video.mp4"
			payloads := map[string]string{rel: "recording", rel + ".part": "partial", rel + ".part.json": "checkpoint"}
			var slides []store.Slide
			if kind == "slides" {
				rel = lec.Dir + "/slides"
				payloads = map[string]string{rel + "/section/first.jpg": "image", rel + "/index.json": "{}"}
				slides = []store.Slide{{Idx: 1, TSec: 5, Path: rel + "/section/first.jpg", RemoteURL: "https://example.test/frame"}}
				if err := l.Store.ReplaceSlides(ctx, lec.ID, slides); err != nil {
					t.Fatal(err)
				}
			}
			var wantFreed int64
			for p, text := range payloads {
				if err := os.MkdirAll(l.Abs(path.Dir(p)), 0700); err != nil {
					t.Fatal(err)
				}
				if err := os.WriteFile(l.Abs(p), []byte(text), 0600); err != nil {
					t.Fatal(err)
				}
				wantFreed += int64(len(text))
			}
			if err := l.Store.PutAsset(ctx, store.Asset{Kind: kind, Path: rel, LectureID: lec.ID, Bytes: wantFreed}); err != nil {
				t.Fatal(err)
			}
			if kind == "slides" {
				if err := l.Store.PutAsset(ctx, store.Asset{Kind: kind, Path: rel + "/section", LectureID: lec.ID}); err != nil {
					t.Fatal(err)
				}
			}
			if err := l.WriteLectureJSON(ctx, lec.ID); err != nil {
				t.Fatal(err)
			}
			manifest := l.Abs(lec.Dir + "/lecture.json")
			var original []byte
			if tc.missingManifest {
				if err := os.Remove(manifest); err != nil {
					t.Fatal(err)
				}
			} else {
				original, err = os.ReadFile(manifest)
				if err != nil {
					t.Fatal(err)
				}
			}
			checkSlides := func(p string) {
				t.Helper()
				if len(slides) == 0 {
					return
				}
				got, err := l.Store.Slides(ctx, lec.ID)
				if err != nil || len(got) != 1 || got[0].Path != p || got[0].RemoteURL != slides[0].RemoteURL {
					t.Fatalf("slide paths = %+v, %v", got, err)
				}
			}
			allow := rejectMirrorCommit(t, l.Store.DB, "DELETE ON assets WHEN OLD.kind = '"+kind+"'")
			freed, err := l.RemoveAsset(ctx, lec.ID, kind)
			requireMirrorCommitFailure(t, err)
			for p, want := range payloads {
				if got, err := os.ReadFile(l.Abs(p)); err != nil || string(got) != want {
					t.Fatalf("rejected removal changed %s: %q, %v", p, got, err)
				}
			}
			got, readErr := os.ReadFile(manifest)
			if tc.missingManifest {
				if !os.IsNotExist(readErr) {
					t.Fatalf("rejected removal created the first manifest: %v", readErr)
				}
			} else if readErr != nil || !bytes.Equal(got, original) {
				t.Fatalf("rejected removal changed the manifest: %v", readErr)
			}
			if freed != 0 || journals(t, l) != 0 {
				t.Fatalf("rejected removal reported bytes freed or retained a journal: %d", freed)
			}
			if kind == "slides" {
				checkSlides(slides[0].Path)
			}
			allow()
			if freed, err := l.RemoveAsset(ctx, lec.ID, kind); err != nil || freed != wantFreed {
				t.Fatalf("retry freed %d, %v, want %d", freed, err, wantFreed)
			}
			for p := range payloads {
				if _, err := os.Lstat(l.Abs(p)); !os.IsNotExist(err) {
					t.Fatalf("removed artifact still present %s: %v", p, err)
				}
			}
			if _, err := l.Reindex(ctx); err != nil {
				t.Fatal(err)
			}
			assets, err := l.Store.Assets(ctx, lec.ID)
			if err != nil {
				t.Fatal(err)
			}
			for _, a := range assets {
				if a.Kind == kind {
					t.Fatalf("reindex restored removed media: %+v", a)
				}
			}
			checkSlides("")
		})
	}
}
