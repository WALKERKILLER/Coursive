package server

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/datasync"
	"github.com/walkerkiller/coursive/daemon/internal/events"
	"github.com/walkerkiller/coursive/daemon/internal/library"
	"github.com/walkerkiller/coursive/daemon/internal/store"
)

func folderIntegratedServer(t *testing.T, exchange string) *Server {
	t.Helper()
	base := t.TempDir()
	root, data := filepath.Join(base, "library[OS]"), filepath.Join(base, "data[OS]")
	for _, dir := range []string{root, data} {
		if err := os.Mkdir(dir, 0700); err != nil {
			t.Fatal(err)
		}
	}
	st, err := store.Open(filepath.Join(root, "library.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { st.Close() })
	lib, err := library.Open(root, st)
	if err != nil {
		t.Fatal(err)
	}
	s := &Server{St: st, Lib: lib, Bus: events.New(), Ctx: context.Background(), Token: "fixture"}
	s.Data = &datasync.Service{Roots: datasync.Roots{Library: root, Data: data}, ApplyFiles: lib.ApplySyncFiles, CourseState: s.CourseState, MergeCourseState: s.MergeCourseState, Changed: s.DataArrived}
	if _, err := s.Data.Configure(s.Ctx, datasync.Settings{Kind: "folder", LocalFolder: exchange, CourseIDs: []string{"pilot"}}); err != nil {
		t.Fatal(err)
	}
	return s
}
func putFolderIntegration(t *testing.T, root, rel, body string) {
	t.Helper()
	p := filepath.Join(root, rel)
	if err := os.MkdirAll(filepath.Dir(p), 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(p, []byte(body), 0600); err != nil {
		t.Fatal(err)
	}
}
func syncIntegrated(t *testing.T, s *Server) {
	t.Helper()
	if _, err := s.Data.Sync(s.Ctx); err != nil {
		t.Fatal(err)
	}
}

func TestSyncSettingsFailureLeavesConnectionIntact(t *testing.T) {
	for _, action := range []string{"change directory", "disable automatic sync", "disconnect"} {
		t.Run(action, func(t *testing.T) {
			s := folderIntegratedServer(t, t.TempDir())
			s.Data.SetAuto(true)
			before := s.Data.Status()
			if !before.Auto {
				t.Fatal("automatic sync was not enabled for the fixture")
			}
			events := 0
			s.Data.Publish = func(kind string, _ any) {
				if kind == "sync_changed" {
					events++
				}
			}

			var method, path, body string
			switch action {
			case "change directory":
				settings, err := json.Marshal(datasync.Settings{
					Kind: "folder", LocalFolder: t.TempDir(), CourseIDs: before.CourseIDs,
				})
				if err != nil {
					t.Fatal(err)
				}
				method, path, body = http.MethodPut, "/api/sync", string(settings)
			case "disable automatic sync":
				method, path, body = http.MethodPost, "/api/sync/auto", `{"auto":false}`
			case "disconnect":
				method, path = http.MethodDelete, "/api/sync"
			}
			handler := s.Handler()
			request := func() *httptest.ResponseRecorder {
				req := httptest.NewRequest(method, path, strings.NewReader(body))
				req.Header.Set("Authorization", "Bearer "+s.Token)
				resp := httptest.NewRecorder()
				handler.ServeHTTP(resp, req)
				return resp
			}
			config := filepath.Join(s.Data.Roots.Data, "sync.json")
			backup := config + ".previous"
			if err := os.Rename(config, backup); err != nil {
				t.Fatal(err)
			}
			if err := os.Mkdir(config, 0700); err != nil {
				t.Fatal(err)
			}
			if r := request(); r.Code != http.StatusInternalServerError || strings.Contains(r.Body.String(), config) {
				t.Fatalf("failed save must return a safe 500: %d %s", r.Code, r.Body)
			}
			after := s.Data.Status()
			if after.Configured != before.Configured || after.LocalFolder != before.LocalFolder || after.Auto != before.Auto || events != 0 {
				t.Fatalf("failed save changed running connection: before=%+v after=%+v events=%d", before, after, events)
			}
			if err := os.Remove(config); err != nil {
				t.Fatal(err)
			}
			if err := os.Rename(backup, config); err != nil {
				t.Fatal(err)
			}
			if r := request(); r.Code != http.StatusOK {
				t.Fatalf("retry: %d %s", r.Code, r.Body)
			}
			restarted := (&datasync.Service{Roots: s.Data.Roots}).Status()
			after = s.Data.Status()
			if restarted.Configured != after.Configured || restarted.LocalFolder != after.LocalFolder || restarted.Auto != after.Auto {
				t.Fatalf("retry was lost after restart: saved=%+v after=%+v", restarted, after)
			}
			switch action {
			case "change directory":
				if !after.Configured || after.LocalFolder == before.LocalFolder || events != 1 {
					t.Fatalf("new folder not installed: %+v events=%d", after, events)
				}
			case "disable automatic sync":
				if !after.Configured || after.Auto || events != 0 {
					t.Fatalf("setting not installed: %+v events=%d", after, events)
				}
			case "disconnect":
				if after.Configured || after.Auto || events != 1 {
					t.Fatalf("old connection still active: %+v events=%d", after, events)
				}
			}
		})
	}
}

func TestFolderSyncOnResumeHonorsAutoAndKeepsManualSync(t *testing.T) {
	s := folderIntegratedServer(t, t.TempDir())
	putFolderIntegration(t, s.Lib.Root, "courses/pilot/course.json", `{"id":"pilot","title":"OS"}`)
	finished := make(chan datasync.Result, 1)
	s.Data.Publish = func(kind string, data any) {
		if kind == "sync_done" {
			finished <- data.(datasync.Result)
		}
	}
	handler := s.Handler()
	run := func(path string) datasync.Status {
		t.Helper()
		r := httptest.NewRequest(http.MethodPost, path, nil)
		r.Header.Set("Authorization", "Bearer "+s.Token)
		w := httptest.NewRecorder()
		handler.ServeHTTP(w, r)
		var status datasync.Status
		if w.Code != http.StatusOK || json.Unmarshal(w.Body.Bytes(), &status) != nil {
			t.Fatalf("start sync: %d %s", w.Code, w.Body)
		}
		return status
	}
	expectUpload := func() {
		t.Helper()
		select {
		case r := <-finished:
			if r.Uploaded != 1 || r.Error != "" {
				t.Fatalf("expected one upload: %+v", r)
			}
		case <-time.After(5 * time.Second):
			t.Fatal("sync did not finish")
		}
		if err := s.Data.WaitForLibraryWrite(t.Context(), func() error { return nil }); err != nil {
			t.Fatal(err)
		}
	}
	if run("/api/sync/folder/resume").Running {
		expectUpload()
		t.Fatal("resuming started a transfer with Auto disabled")
	}
	if !run("/api/sync/run").Running {
		t.Fatal("explicit sync was not accepted with Auto disabled")
	}
	expectUpload()
	s.Data.SetAuto(true)
	putFolderIntegration(t, s.Lib.Root, "courses/pilot/note.md", "a new note")
	if !run("/api/sync/folder/resume").Running {
		t.Fatal("resume sync was not accepted with Auto enabled")
	}
	expectUpload()
	if err := s.Data.Disconnect(); err != nil {
		t.Fatal(err)
	}
	if status := run("/api/sync/folder/resume"); status.Configured || status.Running {
		t.Fatalf("a disconnected resume must return the current status: %+v", status)
	}
}

func TestPartialRestoreIndexesCompletedNotes(t *testing.T) {
	exchange := t.TempDir()
	a, b := folderIntegratedServer(t, exchange), folderIntegratedServer(t, exchange)
	note, err := a.Lib.SaveNote(a.Ctx, store.Note{ID: "partial", Title: "A review", Body: "Keep this note"})
	if err != nil {
		t.Fatal(err)
	}
	putFolderIntegration(t, a.Lib.Root, "notes/zzz/blocked.md", "later entry")
	putFolderIntegration(t, b.Lib.Root, "notes/zzz", "block the second file's parent")
	var archive bytes.Buffer
	if err := a.Data.Export(a.Ctx, &archive, false); err != nil {
		t.Fatal(err)
	}
	preview, err := b.Data.Receive(b.Ctx, &archive)
	if err != nil {
		t.Fatal(err)
	}
	result, err := b.Data.Restore(b.Ctx, preview.ID, "overwrite")
	if err == nil || result.Written != 1 {
		t.Fatalf("expected the second file to fail after one write: %+v, %v", result, err)
	}
	if _, err := os.Stat(b.Lib.Abs(note.Path)); err != nil {
		t.Fatalf("completed note is absent: %v", err)
	}
	if got, err := b.St.Note(b.Ctx, note.ID); err != nil || got.Body != note.Body {
		t.Fatalf("completed note never reached the index: %+v, %v", got, err)
	}
	if err := os.Remove(b.Lib.Abs("notes/zzz")); err != nil {
		t.Fatal(err)
	}
	if result, err := b.Data.Restore(b.Ctx, preview.ID, "overwrite"); err != nil || result.Written != 1 {
		t.Fatalf("retry lost the restore preview or copied the finished file again: %+v, %v", result, err)
	}
}

func TestSyncSettingsReturnConflictDuringLibraryWrite(t *testing.T) {
	s := folderIntegratedServer(t, t.TempDir())
	if err := s.Data.WithLibraryWrite(func() error {
		handler := s.Handler()
		for _, req := range []*http.Request{
			httptest.NewRequest("DELETE", "/api/sync", nil),
			httptest.NewRequest("PUT", "/api/sync", strings.NewReader(`{"url":"http://127.0.0.1:1/dav","user":"review"}`)),
		} {
			req.Header.Set("Authorization", "Bearer fixture")
			w := httptest.NewRecorder()
			handler.ServeHTTP(w, req)
			if w.Code != http.StatusConflict || !s.Data.Status().Configured {
				t.Fatalf("%s during local transfer = %d, %s", req.Method, w.Code, w.Body.String())
			}
		}
		return nil
	}); err != nil {
		t.Fatal(err)
	}
}

func TestFolderSyncRetriesFailedIndexWithoutDownloadingAgain(t *testing.T) {
	exchange := t.TempDir()
	a, b := folderIntegratedServer(t, exchange), folderIntegratedServer(t, exchange)
	putFolderIntegration(t, a.Lib.Root, "courses/pilot/course.json", `{"id":"pilot","title":"Pilot"}`)
	putFolderIntegration(t, a.Lib.Root, "courses/pilot/one/lecture.json", `{"id":"one","course_id":"pilot","title":"One"}`)
	if _, err := a.Lib.Reindex(a.Ctx); err != nil {
		t.Fatal(err)
	}
	note, err := a.Lib.SaveNote(a.Ctx, store.Note{ID: "retry", LectureID: "one", Title: "Review", Body: "Keep this note"})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := b.St.DB.Exec(`CREATE TRIGGER block_note_reindex BEFORE INSERT ON notes
		WHEN NEW.id='retry' BEGIN SELECT RAISE(FAIL,'temporary index failure'); END;`); err != nil {
		t.Fatal(err)
	}
	events, unsubscribe := b.Bus.Subscribe()
	defer unsubscribe()
	syncIntegrated(t, a)
	first, err := b.Data.Sync(b.Ctx)
	if err != nil || first.Downloaded == 0 {
		t.Fatalf("file transfer failed: %+v, %v", first, err)
	}
	if raw, err := os.ReadFile(b.Lib.Abs(note.Path)); err != nil || !strings.Contains(string(raw), note.Body) {
		t.Fatalf("expected downloaded Markdown before index retry: %q, %v", raw, err)
	}
	if len(first.Errors) == 0 || len(events) != 0 {
		t.Errorf("unsuccessful refresh was reported as complete: %+v, events=%d", first, len(events))
	}
	if _, err := b.St.DB.Exec("DROP TRIGGER block_note_reindex"); err != nil {
		t.Fatal(err)
	}
	b.Data = &datasync.Service{Roots: b.Data.Roots, ApplyFiles: b.Lib.ApplySyncFiles, CourseState: b.CourseState, MergeCourseState: b.MergeCourseState, Changed: b.DataArrived}
	retry, err := b.Data.Sync(b.Ctx)
	if err != nil || retry.Downloaded+retry.Deleted != 0 || len(retry.Errors) != 0 {
		t.Fatalf("retry transferred bytes or retained a failure: %+v, %v", retry, err)
	}
	if got, err := b.St.Note(b.Ctx, note.ID); err != nil || got.Body != note.Body {
		t.Fatalf("unchanged sync did not retry the index: %+v, %v", got, err)
	}
	if len(events) == 0 {
		t.Fatal("successful retry did not publish page refresh events")
	}
	for len(events) > 0 {
		<-events
	}
	syncIntegrated(t, b)
	if len(events) != 0 {
		t.Fatalf("successful projection ran again on idle sync: %d events", len(events))
	}
}

func assertIntegrationBytes(t *testing.T, root, rel, want string) {
	t.Helper()
	b, err := os.ReadFile(filepath.Join(root, rel))
	if err != nil || string(b) != want {
		t.Fatalf("%s: %q %v", rel, b, err)
	}
}

func TestFolderImportReindexesFilesSessionsAndUserState(t *testing.T) {
	exchange := t.TempDir()
	a, b := folderIntegratedServer(t, exchange), folderIntegratedServer(t, exchange)
	putFolderIntegration(t, a.Lib.Root, "courses/pilot/course.json", `{"id":"pilot","title":"Pilot"}`)
	putFolderIntegration(t, a.Lib.Root, "courses/pilot/one/lecture.json", `{"id":"one","course_id":"pilot","title":"One"}`)
	quiz := `{"quiz":{"id":"q1","course_id":"pilot","title":"Quiz"},"attempts":[]}`
	putFolderIntegration(t, a.Lib.Root, "quizzes/q1.json", quiz)
	putFolderIntegration(t, a.Data.Roots.Data, "agent/sessions-meta.json", `{"s1":{"kind":"course","course_id":"pilot"}}`)
	session := "{\"type\":\"session\",\"id\":\"s1\"}\n"
	putFolderIntegration(t, a.Data.Roots.Data, "agent/sessions/s1.jsonl", session)
	putFolderIntegration(t, b.Data.Roots.Data, "agent/sessions-meta.json", `{"private":{"kind":"chat"}}`)
	if _, err := a.Lib.Reindex(a.Ctx); err != nil {
		t.Fatal(err)
	}
	if err := a.St.SavePlayback(a.Ctx, "one", store.Playback{PositionMs: 1000, Speed: 1}); err != nil {
		t.Fatal(err)
	}
	if _, err := a.St.AddBookmark(a.Ctx, store.Bookmark{LectureID: "one", TMs: 500, Label: "keep"}); err != nil {
		t.Fatal(err)
	}
	for i := 0; i < 3; i++ {
		syncIntegrated(t, a)
		syncIntegrated(t, b)
	}
	lecture, err := b.St.Lecture(b.Ctx, "one")
	if err != nil || lecture.CourseID != "pilot" {
		t.Fatal(lecture, err)
	}
	playback, err := b.St.Playback(b.Ctx, "one")
	if err != nil || playback.PositionMs != 1000 {
		t.Fatal(playback, err)
	}
	bookmarks, err := b.St.Bookmarks(b.Ctx, "one")
	if err != nil || len(bookmarks) != 1 {
		t.Fatal(bookmarks, err)
	}
	raw, err := os.ReadFile(filepath.Join(b.Data.Roots.Data, "agent/sessions-meta.json"))
	if err != nil {
		t.Fatal(err)
	}
	var meta map[string]map[string]string
	if err := json.Unmarshal(raw, &meta); err != nil {
		t.Fatal(err)
	}
	if meta["s1"]["course_id"] != "pilot" || meta["private"]["kind"] != "chat" {
		t.Fatalf("metadata: %s", raw)
	}
	assertIntegrationBytes(t, b.Data.Roots.Data, "agent/sessions/s1.jsonl", session)
	assertIntegrationBytes(t, b.Lib.Root, "quizzes/q1.json", quiz)
}

func TestFolderImportPrefersSyncedSlidesOverACachedRemoteListing(t *testing.T) {
	exchange := t.TempDir()
	a, b := folderIntegratedServer(t, exchange), folderIntegratedServer(t, exchange)
	putFolderIntegration(t, a.Lib.Root, "courses/pilot/course.json", `{"id":"pilot","title":"Pilot"}`)
	putFolderIntegration(t, a.Lib.Root, "courses/pilot/one/lecture.json", `{"id":"one","course_id":"pilot","title":"One"}`)
	if _, err := a.Lib.Reindex(a.Ctx); err != nil {
		t.Fatal(err)
	}
	syncIntegrated(t, a)
	syncIntegrated(t, b)
	remote := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.Write([]byte("remote fallback"))
	}))
	defer remote.Close()
	cache := []store.Slide{
		{Idx: 1, TSec: 0, RemoteURL: remote.URL + "/first"},
		{Idx: 2, TSec: 11, RemoteURL: remote.URL + "/second"},
	}
	if err := b.St.SeedRemoteSlides(b.Ctx, "one", cache); err != nil {
		t.Fatal(err)
	}
	b.slideHeaders.Store("one", map[string]map[string]string{})
	inputs := []library.SlideDownload{{Name: "first.jpg", TSec: 0}, {Name: "second.jpg", TSec: 11}}
	if err := a.Lib.DownloadSlides(a.Ctx, "one", inputs, func(targets []library.SlideDownloadTarget) error {
		return os.WriteFile(targets[0].Destination, []byte("local snapshot"), 0600)
	}); err != nil {
		t.Fatal(err)
	}
	syncIntegrated(t, a)
	syncIntegrated(t, b)
	readFrame := func(idx, want string) {
		t.Helper()
		req := httptest.NewRequest(http.MethodGet, "/test/slide", nil)
		req.SetPathValue("id", "one")
		req.SetPathValue("idx", idx)
		out := httptest.NewRecorder()
		b.slideImage(out, req)
		if out.Code != http.StatusOK || out.Body.String() != want {
			t.Fatalf("slide %s = %d %q, want %q", idx, out.Code, out.Body.String(), want)
		}
	}
	readFrame("1", "local snapshot")
	readFrame("2", "remote fallback")
	if _, err := a.Lib.RemoveAsset(a.Ctx, "one", "slides"); err != nil {
		t.Fatal(err)
	}
	syncIntegrated(t, a)
	syncIntegrated(t, b)
	readFrame("1", "remote fallback")
	lecture, err := b.St.Lecture(b.Ctx, "one")
	if err != nil || len(lecture.Assets) != 0 {
		t.Fatalf("reindex retained the removed slide directory: %+v, %v", lecture.Assets, err)
	}
}

func TestFolderImportRetractsRemovedRecordingAndTranscript(t *testing.T) {
	exchange := t.TempDir()
	a, b := folderIntegratedServer(t, exchange), folderIntegratedServer(t, exchange)
	for _, device := range []*Server{a, b} {
		settings := datasync.Settings{Kind: "folder", LocalFolder: exchange, CourseIDs: []string{"pilot"}, Media: true, Video: new(true)}
		if _, err := device.Data.Configure(device.Ctx, settings); err != nil {
			t.Fatal(err)
		}
	}
	putFolderIntegration(t, a.Lib.Root, "courses/pilot/course.json", `{"id":"pilot","title":"Pilot"}`)
	putFolderIntegration(t, a.Lib.Root, "courses/pilot/one/lecture.json", `{"id":"one","course_id":"pilot","title":"One"}`)
	if _, err := a.Lib.Reindex(a.Ctx); err != nil {
		t.Fatal(err)
	}
	if err := a.Lib.DownloadVideo(a.Ctx, "one", library.LectureVideoMetadata{DurationS: 120}, func(dest string, publish func(string) error) error {
		if err := os.WriteFile(dest+".part", []byte("recording"), 0600); err != nil {
			return err
		}
		return publish(dest + ".part")
	}); err != nil {
		t.Fatal(err)
	}
	const text = "synchronousarchivemarker"
	if err := a.Lib.SaveTranscript(a.Ctx, "one", []store.Segment{{StartMs: 5, EndMs: 500, Text: text}}, "fixture"); err != nil {
		t.Fatal(err)
	}
	syncIntegrated(t, a)
	syncIntegrated(t, b)
	lecture, err := b.St.Lecture(b.Ctx, "one")
	if err != nil || len(lecture.Assets) != 2 || lecture.Segments != 1 {
		t.Fatalf("initial synced lecture = %+v, %v", lecture, err)
	}
	if err := b.St.SavePlayback(b.Ctx, "one", store.Playback{PositionMs: 1000, Speed: 1}); err != nil {
		t.Fatal(err)
	}
	if _, err := b.St.AddBookmark(b.Ctx, store.Bookmark{LectureID: "one", TMs: 500, Label: "keep"}); err != nil {
		t.Fatal(err)
	}
	if hits, err := b.St.Search(b.Ctx, text, "pilot", 10); err != nil || len(hits) == 0 {
		t.Fatalf("initial synced transcript did not enter search: %+v, %v", hits, err)
	}
	for _, kind := range []string{"video", "transcript"} {
		if _, err := a.Lib.RemoveAsset(a.Ctx, "one", kind); err != nil {
			t.Fatal(err)
		}
	}
	syncIntegrated(t, a)
	syncIntegrated(t, b)
	for _, name := range []string{library.DownloadedVideoFilename, "transcript.srt", "transcript.md"} {
		if _, err := os.Lstat(b.Lib.Abs(lecture.Dir + "/" + name)); !os.IsNotExist(err) {
			t.Fatalf("removed file survived delivery: %s, %v", name, err)
		}
	}
	if after, err := b.St.Lecture(b.Ctx, "one"); err != nil || len(after.Assets) != 0 || after.Segments != 0 {
		t.Fatalf("receiver retained deleted library data: %+v, %v", after, err)
	}
	if hits, err := b.St.Search(b.Ctx, text, "pilot", 10); err != nil || len(hits) != 0 {
		t.Fatalf("deleted transcript remained searchable: %+v, %v", hits, err)
	}
	if playback, err := b.St.Playback(b.Ctx, "one"); err != nil || playback.PositionMs != 1000 {
		t.Fatalf("removal changed playback position: %+v, %v", playback, err)
	}
	if marks, err := b.St.Bookmarks(b.Ctx, "one"); err != nil || len(marks) != 1 || marks[0].Label != "keep" {
		t.Fatalf("removal changed bookmarks: %+v, %v", marks, err)
	}
}

func TestFolderImportRetractsRemovedTimeline(t *testing.T) {
	exchange := t.TempDir()
	a, b := folderIntegratedServer(t, exchange), folderIntegratedServer(t, exchange)
	putFolderIntegration(t, a.Lib.Root, "courses/pilot/course.json", `{"id":"pilot","title":"Pilot"}`)
	putFolderIntegration(t, a.Lib.Root, "courses/pilot/one/lecture.json", `{"id":"one","course_id":"pilot","title":"One"}`)
	if _, err := a.Lib.Reindex(a.Ctx); err != nil {
		t.Fatal(err)
	}
	if _, err := a.Lib.SaveTimeline(a.Ctx, "one", []store.Chapter{{Title: "Lecture outline"}}); err != nil {
		t.Fatal(err)
	}
	syncIntegrated(t, a)
	syncIntegrated(t, b)
	if got, err := b.St.Timeline(b.Ctx, "one"); err != nil || len(got) != 1 || got[0].Title != "Lecture outline" {
		t.Fatalf("initial synced timeline: %+v, %v", got, err)
	}
	if err := a.Lib.DeleteTimeline(a.Ctx, "one"); err != nil {
		t.Fatal(err)
	}
	if _, err := a.Lib.SaveNote(a.Ctx, store.Note{LectureID: "one", Title: "Review", Body: "Continue the next chapter"}); err != nil {
		t.Fatal(err)
	}
	syncIntegrated(t, a)
	syncIntegrated(t, b)
	if _, err := os.Lstat(b.Lib.Abs("courses/pilot/one/timeline.txt")); !os.IsNotExist(err) {
		t.Fatalf("removed timeline file survived delivery: %v", err)
	}
	if got, err := b.St.Timeline(b.Ctx, "one"); err != nil || len(got) != 0 {
		t.Fatalf("receiver retained deleted chapters: %+v, %v", got, err)
	}
}

func TestFolderRestoreCannotOverwriteAnotherCourseQuiz(t *testing.T) {
	s := folderIntegratedServer(t, t.TempDir())
	putFolderIntegration(t, s.Lib.Root, "courses/pilot/course.json", `{"id":"pilot"}`)
	original := `{"quiz":{"course_id":"other"},"attempts":[]}`
	putFolderIntegration(t, s.Lib.Root, "quizzes/q.json", original)
	putFolderIntegration(t, s.Lib.Root, datasync.ConflictDir+"/folder-test/course-data/pilot/quizzes/q.json", `{"quiz":{"course_id":"pilot"},"attempts":[]}`)
	rows, err := s.folderConflicts(nil, httptest.NewRequest("GET", "/", nil))
	if err != nil {
		t.Fatal(err)
	}
	id := rows.([]map[string]any)[0]["id"].(string)
	hash, err := fileDigest(filepath.Join(s.Lib.Root, "quizzes/q.json"))
	if err != nil {
		t.Fatal(err)
	}
	body, _ := json.Marshal(map[string]string{"action": "restore", "expected_hash": hash})
	r := httptest.NewRequest("POST", "/api/sync/folder/conflicts/"+id+"/resolve", strings.NewReader(string(body)))
	r.Header.Set("Authorization", "Bearer fixture")
	w := httptest.NewRecorder()
	s.Handler().ServeHTTP(w, r)
	if w.Code < 400 {
		t.Fatalf("restore crossed course scope: %d %s", w.Code, w.Body.String())
	}
	assertIntegrationBytes(t, s.Lib.Root, "quizzes/q.json", original)
}

func TestFolderNullPrivateIndexesReturnErrors(t *testing.T) {
	for _, kind := range []string{"sessions", "resolutions"} {
		t.Run(kind, func(t *testing.T) {
			s := folderIntegratedServer(t, t.TempDir())
			switch kind {
			case "sessions":
				putFolderIntegration(t, s.Data.Roots.Data, "agent/sessions-meta.json", "null")
				putFolderIntegration(t, s.Data.Roots.Data, "agent/course-sessions/pilot.json", `{"s1":{"kind":"course","course_id":"pilot"}}`)
				if err := s.Data.MergeFolderSessionMetadata(); err == nil {
					t.Fatal("null metadata accepted")
				}
			case "resolutions":
				putFolderIntegration(t, s.Data.Roots.Data, "folder-conflicts-resolved.json", "null")
				if err := s.markFolderConflict("fixture"); err == nil {
					t.Fatal("null resolution index accepted")
				}
			}
		})
	}
}

func TestFolderRestoreSelectedNoteKeepsBackupAndRejectsStalePreview(t *testing.T) {
	s := folderIntegratedServer(t, t.TempDir())
	putFolderIntegration(t, s.Lib.Root, "courses/pilot/course.json", `{"id":"pilot"}`)
	target := "courses/pilot/note.md"
	putFolderIntegration(t, s.Lib.Root, target, "current")
	recovery := datasync.ConflictDir + "/folder-test/library/" + target
	putFolderIntegration(t, s.Lib.Root, recovery, "recovered")
	rows, err := s.folderConflicts(nil, httptest.NewRequest("GET", "/", nil))
	if err != nil {
		t.Fatal(err)
	}
	id := rows.([]map[string]any)[0]["id"].(string)
	hash, err := fileDigest(filepath.Join(s.Lib.Root, target))
	if err != nil {
		t.Fatal(err)
	}
	resolve := func(hash string) int {
		raw, _ := json.Marshal(map[string]string{"action": "restore", "expected_hash": hash})
		r := httptest.NewRequest("POST", "/api/sync/folder/conflicts/"+id+"/resolve", strings.NewReader(string(raw)))
		r.Header.Set("Authorization", "Bearer fixture")
		w := httptest.NewRecorder()
		s.Handler().ServeHTTP(w, r)
		return w.Code
	}
	putFolderIntegration(t, s.Lib.Root, target, "saved after preview")
	if status := resolve(hash); status != 409 {
		t.Fatalf("stale preview: %d", status)
	}
	assertIntegrationBytes(t, s.Lib.Root, target, "saved after preview")
	hash, err = fileDigest(filepath.Join(s.Lib.Root, target))
	if err != nil {
		t.Fatal(err)
	}
	if status := resolve(hash); status != 200 {
		t.Fatalf("valid restore: %d", status)
	}
	assertIntegrationBytes(t, s.Lib.Root, target, "recovered")
	assertIntegrationBytes(t, s.Lib.Root, recovery, "recovered")
	conflicts := filepath.Join(s.Lib.Root, datasync.ConflictDir)
	entries, err := os.ReadDir(conflicts)
	if err != nil {
		t.Fatal(err)
	}
	var backups []string
	for _, entry := range entries {
		if entry.IsDir() && strings.HasPrefix(entry.Name(), "manual-") {
			backups = append(backups, entry.Name())
		}
	}
	if len(backups) != 1 {
		t.Fatalf("expected one manual backup: %v", backups)
	}
	assertIntegrationBytes(t, conflicts, filepath.Join(backups[0], "library", target), "saved after preview")
}

func TestFolderRestoreRefreshesInstalledFilesWhenAcknowledgementFails(t *testing.T) {
	if runtime.GOOS == "windows" || os.Geteuid() == 0 {
		t.Skip("requires POSIX permissions and a non-root user")
	}
	s := folderIntegratedServer(t, t.TempDir())
	putFolderIntegration(t, s.Lib.Root, "courses/pilot/course.json", `{"id":"pilot"}`)
	target := "courses/pilot/note.md"
	putFolderIntegration(t, s.Lib.Root, target, "original")
	putFolderIntegration(t, s.Lib.Root, datasync.ConflictDir+"/folder-test/library/"+target, "restored")
	rows, err := s.folderConflicts(nil, httptest.NewRequest("GET", "/", nil))
	if err != nil {
		t.Fatal(err)
	}
	id := rows.([]map[string]any)[0]["id"].(string)
	hash, err := fileDigest(filepath.Join(s.Lib.Root, target))
	if err != nil {
		t.Fatal(err)
	}
	raw, _ := json.Marshal(map[string]string{"action": "restore", "expected_hash": hash})
	if err := os.Chmod(s.Data.Roots.Data, 0500); err != nil {
		t.Fatal(err)
	}
	defer os.Chmod(s.Data.Roots.Data, 0700)
	messages, unsubscribe := s.Bus.Subscribe()
	defer unsubscribe()
	req := httptest.NewRequest("POST", "/api/sync/folder/conflicts/"+id+"/resolve", strings.NewReader(string(raw)))
	req.Header.Set("Authorization", "Bearer fixture")
	w := httptest.NewRecorder()
	s.Handler().ServeHTTP(w, req)
	if w.Code < 400 {
		t.Fatal("acknowledgement write unexpectedly succeeded")
	}
	assertIntegrationBytes(t, s.Lib.Root, target, "restored")
	refreshed := false
	for len(messages) > 0 {
		if strings.Contains(string(<-messages), `"type":"notes_changed"`) {
			refreshed = true
		}
	}
	if !refreshed {
		t.Fatal("installed content left invisible after acknowledgement error")
	}
}

func TestFolderRestoreRequiresActiveCourseScope(t *testing.T) {
	s := folderIntegratedServer(t, t.TempDir())
	putFolderIntegration(t, s.Lib.Root, "courses/pilot/course.json", `{"id":"pilot"}`)
	target := "courses/pilot/note.md"
	putFolderIntegration(t, s.Lib.Root, target, "current")
	putFolderIntegration(t, s.Lib.Root, datasync.ConflictDir+"/folder-test/library/"+target, "recovered")
	rows, err := s.folderConflicts(nil, httptest.NewRequest("GET", "/", nil))
	if err != nil {
		t.Fatal(err)
	}
	id := rows.([]map[string]any)[0]["id"].(string)
	hash, err := fileDigest(filepath.Join(s.Lib.Root, target))
	if err != nil {
		t.Fatal(err)
	}
	if err := s.Data.Disconnect(); err != nil {
		t.Fatal(err)
	}
	body, _ := json.Marshal(map[string]string{"action": "restore", "expected_hash": hash})
	req := httptest.NewRequest("POST", "/api/sync/folder/conflicts/"+id+"/resolve", strings.NewReader(string(body)))
	req.Header.Set("Authorization", "Bearer fixture")
	w := httptest.NewRecorder()
	s.Handler().ServeHTTP(w, req)
	if w.Code < 400 {
		t.Fatal("disconnected scope allowed restoration")
	}
	assertIntegrationBytes(t, s.Lib.Root, target, "current")
}
