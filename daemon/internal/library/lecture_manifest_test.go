package library

import (
	"bytes"
	"encoding/json"
	"errors"
	"os"
	"slices"
	"strings"
	"testing"
	"time"
)

func TestLectureManifestRefreshPreservesUnownedFields(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := t.Context()
	asset, err := l.ImportCourseware(ctx, "one", "原课件.pdf", strings.NewReader("source"), 1024)
	if err != nil {
		t.Fatal(err)
	}
	lec, err := l.Store.Lecture(ctx, "one")
	if err != nil {
		t.Fatal(err)
	}
	name := l.Abs(lec.Dir + "/lecture.json")
	read := func() map[string]json.RawMessage {
		t.Helper()
		b, err := os.ReadFile(name)
		if err != nil {
			t.Fatal(err)
		}
		var fields map[string]json.RawMessage
		if err := json.Unmarshal(b, &fields); err != nil {
			t.Fatal(err)
		}
		return fields
	}
	fields := read()
	const extra = `{"parser":"external","revision":9007199254740993}`
	fields["extension"] = json.RawMessage(extra)
	if err := writeJSON(name, fields); err != nil {
		t.Fatal(err)
	}
	batch, err := l.PreviewCourseFiles(ctx, "os", []CourseFileEdit{
		{Op: "rename", Path: asset.Path, Name: "新课件.pdf", Version: materialHash([]byte("source"))},
	})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := l.CommitCourseFileBatch(ctx, batch.ID, false); err != nil {
		t.Fatal(err)
	}
	if err := l.WriteLectureJSON(ctx, "one"); err != nil {
		t.Fatal(err)
	}
	fields = read()
	var compact bytes.Buffer
	if err := json.Compact(&compact, fields["extension"]); err != nil || compact.String() != extra {
		t.Fatalf("extension after refresh = %s, %v", fields["extension"], err)
	}
	var files []lectureManifestFile
	if err := json.Unmarshal(fields["files"], &files); err != nil {
		t.Fatal(err)
	}
	want := []string{"courseware/新课件.pdf", "transcript.srt"}
	var paths []string
	for _, f := range files {
		paths = append(paths, f.Path)
	}
	if !slices.Equal(paths, want) {
		t.Fatalf("inventory after refresh = %s", fields["files"])
	}
}

func TestLectureManifestRefreshWaitsForMirroredWrites(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := t.Context()
	l.mirrorMu.Lock()
	started, done := make(chan struct{}), make(chan error, 1)
	go func() {
		close(started)
		done <- l.WriteLectureJSON(ctx, "one")
	}()
	<-started
	select {
	case err := <-done:
		l.mirrorMu.Unlock()
		t.Fatalf("manifest refresh ran during a mirrored write: %v", err)
	case <-time.After(50 * time.Millisecond):
		l.mirrorMu.Unlock()
	}
	if err := <-done; err != nil {
		t.Fatal(err)
	}
}

func TestLectureManifestRefreshLeavesExistingBytesWhenReadFails(t *testing.T) {
	for _, cause := range []string{"foreign lecture", "invalid JSON", "unavailable notes index"} {
		t.Run(cause, func(t *testing.T) {
			l, _ := reviewFixture(t)
			ctx := t.Context()
			lec, err := l.Store.Lecture(ctx, "one")
			if err != nil {
				t.Fatal(err)
			}
			name := l.Abs(lec.Dir + "/lecture.json")
			switch cause {
			case "foreign lecture":
				if err := os.WriteFile(name, []byte(`{"id":"another-lecture","course_id":"os"}`), 0600); err != nil {
					t.Fatal(err)
				}
			case "invalid JSON":
				if err := os.WriteFile(name, []byte(`{"id":`), 0600); err != nil {
					t.Fatal(err)
				}
			case "unavailable notes index":
				if _, err := l.Store.DB.ExecContext(ctx, "DROP TABLE notes"); err != nil {
					t.Fatal(err)
				}
			}
			before, err := os.ReadFile(name)
			if err != nil {
				t.Fatal(err)
			}
			if err := l.WriteLectureJSON(ctx, "one"); err == nil {
				t.Fatal("refresh accepted missing or incompatible input")
			}
			if after, err := os.ReadFile(name); err != nil || !bytes.Equal(before, after) {
				t.Fatalf("failed refresh changed manifest: %s, %v", after, err)
			}
		})
	}
}

func TestLectureManifestRefreshRejectsOversizedFile(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := t.Context()
	lec, err := l.Store.Lecture(ctx, "one")
	if err != nil {
		t.Fatal(err)
	}
	name := l.Abs(lec.Dir + "/lecture.json")
	const oversized = lectureManifestByteLimit + 1
	if err := os.Truncate(name, oversized); err != nil {
		t.Fatal(err)
	}
	if err := l.WriteLectureJSON(ctx, "one"); !errors.Is(err, ErrStudyLimit) {
		t.Fatalf("oversized manifest was not rejected: %v", err)
	}
	info, err := os.Stat(name)
	if err != nil {
		t.Fatal(err)
	}
	if info.Size() != oversized {
		t.Fatalf("refresh replaced the oversized manifest: %d bytes", info.Size())
	}
}
