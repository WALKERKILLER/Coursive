package datasync

import (
	"context"
	"crypto/sha256"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"reflect"
	"runtime"
	"strings"
	"testing"
)

func TestFolderIndexScanRejectsLinkedRecords(t *testing.T) {
	root := t.TempDir()
	const index = "quizzes"
	writeFolderTest(t, root, index+"/quiz.json", "{}")
	paths, err := folderPaths(root, index, ".json")
	if err != nil || len(paths) != 1 || filepath.Base(paths[0]) != "quiz.json" {
		t.Fatalf("scan regular index: %v %v", paths, err)
	}
	if err := os.Symlink("quiz.json", filepath.Join(root, index, "alias.json")); err != nil {
		if runtime.GOOS == "windows" {
			t.Skipf("creating symlinks requires privileges: %v", err)
		}
		t.Fatal(err)
	}
	if paths, err := folderPaths(root, index, ".json"); err == nil || len(paths) != 0 {
		t.Fatalf("scan accepted an alias: %v %v", paths, err)
	}
}

func folderFixture(t *testing.T) (*Service, string) {
	t.Helper()
	root := t.TempDir()
	data := t.TempDir()
	s := &Service{Roots: Roots{Library: root, Data: data}}
	return s, root
}
func writeFolderTest(t *testing.T, root, name, body string) {
	t.Helper()
	p := filepath.Join(root, filepath.FromSlash(name))
	if e := os.MkdirAll(filepath.Dir(p), 0700); e != nil {
		t.Fatal(e)
	}
	if e := os.WriteFile(p, []byte(body), 0600); e != nil {
		t.Fatal(e)
	}
}
func configureTest(t *testing.T, s *Service, folder string) {
	t.Helper()
	_, e := s.Configure(context.Background(), Settings{Kind: "folder", LocalFolder: folder, CourseIDs: []string{"local-pilot"}, Media: true, Video: new(true)})
	if e != nil {
		t.Fatal(e)
	}
}
func runFolderTest(t *testing.T, s *Service) Result {
	t.Helper()
	r, e := s.Sync(context.Background())
	if e != nil {
		t.Fatal(e)
	}
	return r
}
func TestFolderSyncPreservesCourseAndConcurrentEdits(t *testing.T) {
	ctx := context.Background()
	remote := t.TempDir()
	a, ar := folderFixture(t)
	b, br := folderFixture(t)
	writeFolderTest(t, ar, "courses/速成/course.json", `{"id":"local-pilot","title":"速成"}`)
	writeFolderTest(t, ar, "courses/速成/video.mp4", "video")
	writeFolderTest(t, ar, "courses/速成/note.md", "initial")
	writeFolderTest(t, ar, "courses/别的课/course.json", `{"id":"other"}`)
	writeFolderTest(t, a.Roots.Data, "seal.key", "never exported")
	configureTest(t, a, remote)
	configureTest(t, b, remote)
	runFolderTest(t, a)
	runFolderTest(t, b)
	if got, e := os.ReadFile(filepath.Join(br, "courses/速成/video.mp4")); e != nil || string(got) != "video" {
		t.Fatalf("media %q %v", got, e)
	}
	if _, e := os.Stat(filepath.Join(br, "courses/别的课")); !os.IsNotExist(e) {
		t.Fatal("unselected course escaped")
	}
	runFolderTest(t, a)
	writeFolderTest(t, ar, "courses/速成/note.md", "edited a")
	writeFolderTest(t, br, "courses/速成/note.md", "edited b")
	runFolderTest(t, a)
	r := runFolderTest(t, b)
	runFolderTest(t, a)
	if r.Conflicts == 0 {
		t.Fatal("independent edits not retained")
	}
	aa, _ := os.ReadFile(filepath.Join(ar, "courses/速成/note.md"))
	bb, _ := os.ReadFile(filepath.Join(br, "courses/速成/note.md"))
	if string(aa) != string(bb) {
		t.Fatal("did not converge")
	}
	os.Remove(filepath.Join(ar, "courses/速成/video.mp4"))
	runFolderTest(t, a)
	runFolderTest(t, b)
	if _, e := os.Stat(filepath.Join(br, "courses/速成/video.mp4")); !os.IsNotExist(e) {
		t.Fatal("deletion did not propagate")
	}
	// No model, credential or index files appear in published logical paths.
	devices, _ := os.ReadDir(filepath.Join(remote, "devices"))
	for _, d := range devices {
		raw, _ := os.ReadFile(filepath.Join(remote, "devices", d.Name()))
		if strings.Contains(string(raw), "seal.key") || strings.Contains(string(raw), "library.db") {
			t.Fatal("private data published")
		}
	}
	_, _ = ctx, br
}
func TestFolderIncompleteObjectsLeaveWorkingFilesIntact(t *testing.T) {
	remote := t.TempDir()
	a, ar := folderFixture(t)
	b, br := folderFixture(t)
	writeFolderTest(t, ar, "courses/test/course.json", `{"id":"local-pilot"}`)
	writeFolderTest(t, ar, "courses/test/note.md", "one")
	configureTest(t, a, remote)
	configureTest(t, b, remote)
	runFolderTest(t, a)
	runFolderTest(t, b)
	writeFolderTest(t, ar, "courses/test/note.md", "two")
	runFolderTest(t, a)
	h, _ := hashFile(filepath.Join(ar, "courses/test/note.md"))
	object := filepath.Join(remote, "objects", h)
	saved, _ := os.ReadFile(object)
	os.Remove(object)
	if _, e := b.Sync(context.Background()); e == nil {
		t.Fatal("accepted missing object")
	}
	v, _ := os.ReadFile(filepath.Join(br, "courses/test/note.md"))
	if string(v) != "one" {
		t.Fatal("incomplete generation changed library")
	}
	os.WriteFile(object, []byte("bad"), 0600)
	if _, e := b.Sync(context.Background()); e == nil {
		t.Fatal("accepted corrupt object")
	}
	os.WriteFile(object, saved, 0600)
	runFolderTest(t, b)
	v, _ = os.ReadFile(filepath.Join(br, "courses/test/note.md"))
	if string(v) != "two" {
		t.Fatal("retry did not finish")
	}
}
func TestFolderRejectsUnknownVersionsAndSymlinkTarget(t *testing.T) {
	remote := t.TempDir()
	a, ar := folderFixture(t)
	writeFolderTest(t, ar, "courses/test/course.json", `{"id":"local-pilot"}`)
	configureTest(t, a, remote)
	runFolderTest(t, a)
	b, br := folderFixture(t)
	configureTest(t, b, remote)
	outside := t.TempDir()
	os.MkdirAll(filepath.Join(br, "courses"), 0700)
	os.Symlink(outside, filepath.Join(br, "courses/test"))
	if _, e := b.Sync(context.Background()); e == nil {
		t.Fatal("followed local symlink")
	}
	raw, _ := os.ReadFile(filepath.Join(remote, "library.json"))
	var m map[string]any
	json.Unmarshal(raw, &m)
	m["version"] = 99
	raw, _ = json.Marshal(m)
	os.WriteFile(filepath.Join(remote, "library.json"), raw, 0600)
	if _, e := a.Sync(context.Background()); e == nil {
		t.Fatal("accepted new format")
	}
}

func TestFolderPreviewListsRemoteCoursesWithoutLocalLibrary(t *testing.T) {
	remote := t.TempDir()
	a, ar := folderFixture(t)
	writeFolderTest(t, ar, "courses/速成/course.json", `{"id":"local-pilot","title":"速成"}`)
	configureTest(t, a, remote)
	runFolderTest(t, a)
	b, _ := folderFixture(t)
	preview, e := b.FolderPreview(context.Background(), Settings{Kind: "folder", LocalFolder: remote})
	if e != nil {
		t.Fatal(e)
	}
	courses := preview["courses"].(map[string]string)
	if courses["local-pilot"] == "" {
		t.Fatal("new device cannot discover course")
	}
}
func TestRecordMergeKeepsBothAttemptsAndRejectsChangedIDs(t *testing.T) {
	rows, ok := mergeIdentified([][]json.RawMessage{{json.RawMessage(`{"id":"a","v":1}`)}, {json.RawMessage(`{"id":"a","v":1}`), json.RawMessage(`{"id":"b","v":2}`)}})
	if !ok || len(rows) != 2 {
		t.Fatal("lost unique records")
	}
	_, ok = mergeIdentified([][]json.RawMessage{{json.RawMessage(`{"id":"a","v":1}`)}, {json.RawMessage(`{"id":"a","v":2}`)}})
	if ok {
		t.Fatal("silently replaced conflicting record")
	}
}

func TestFolderRejectsOutOfScopeIndexBeforeApplyingFiles(t *testing.T) {
	remote := t.TempDir()
	a, ar := folderFixture(t)
	b, br := folderFixture(t)
	writeFolderTest(t, ar, "courses/pilot/course.json", `{"id":"local-pilot"}`)
	writeFolderTest(t, ar, "courses/pilot/one/lecture.json", `{"id":"lecture","course_id":"other"}`)
	configureTest(t, a, remote)
	configureTest(t, b, remote)
	runFolderTest(t, a)
	if _, err := b.Sync(context.Background()); err == nil {
		t.Fatal("accepted an unselected lecture")
	}
	if _, err := os.Stat(filepath.Join(br, "courses/pilot/course.json")); !os.IsNotExist(err) {
		t.Fatal("partial import before scope validation")
	}
}

func webdavFolderService(t *testing.T, seal func(string) (string, error), unseal func(string) (string, error)) (*Service, string) {
	t.Helper()
	s, root := folderFixture(t)
	s.Seal, s.Unseal = seal, unseal
	return s, root
}

func TestFolderSyncOverWebDAV(t *testing.T) {
	ctx := context.Background()
	srv := davServer(t)
	seal := func(s string) (string, error) { return "sealed:" + s, nil }
	unseal := func(s string) (string, error) { return strings.TrimPrefix(s, "sealed:"), nil }
	a, ar := webdavFolderService(t, seal, unseal)
	b, br := webdavFolderService(t, seal, unseal)
	writeFolderTest(t, ar, "courses/速成/course.json", `{"id":"local-pilot","title":"速成"}`)
	writeFolderTest(t, ar, "courses/速成/note.md", "hello")
	writeFolderTest(t, ar, "courses/别的课/course.json", `{"id":"other"}`)
	pass := "secret"
	for _, d := range []*Service{a, b} {
		if _, e := d.Configure(ctx, Settings{
			Kind: "folder", URL: srv.URL + "/dav/", User: "me", Pass: &pass,
			Folder: "Coursive", CourseIDs: []string{"local-pilot"}, Media: true,
		}); e != nil {
			t.Fatal(e)
		}
	}
	st := a.Status()
	if st.Kind != "folder" || st.URL == "" || !st.Configured || !st.HasPassword || st.Folder != "Coursive" {
		t.Fatalf("status %+v", st)
	}
	runFolderTest(t, a)
	r := runFolderTest(t, b)
	if r.Downloaded == 0 {
		t.Fatalf("nothing downloaded: %+v", r)
	}
	if got, e := os.ReadFile(filepath.Join(br, "courses/速成/note.md")); e != nil || string(got) != "hello" {
		t.Fatalf("note %q %v", got, e)
	}
	if _, e := os.Stat(filepath.Join(br, "courses/别的课")); !os.IsNotExist(e) {
		t.Fatal("unselected course escaped")
	}
	// A second device edit must come back to the first over the same account.
	writeFolderTest(t, br, "courses/速成/note.md", "from b")
	runFolderTest(t, b)
	runFolderTest(t, a)
	if got, e := os.ReadFile(filepath.Join(ar, "courses/速成/note.md")); e != nil || string(got) != "from b" {
		t.Fatalf("round trip %q %v", got, e)
	}
}

func TestFolderSyncRejectsBadWebDAVAccount(t *testing.T) {
	ctx := context.Background()
	srv := davServer(t)
	seal := func(s string) (string, error) { return "sealed:" + s, nil }
	unseal := func(s string) (string, error) { return strings.TrimPrefix(s, "sealed:"), nil }
	s, _ := webdavFolderService(t, seal, unseal)
	bad := "wrong"
	_, e := s.Configure(ctx, Settings{
		Kind: "folder", URL: srv.URL + "/dav/", User: "me", Pass: &bad,
		Folder: "Coursive", CourseIDs: []string{"local-pilot"},
	})
	if e == nil || !strings.Contains(e.Error(), "账号或应用密码不正确") {
		t.Fatalf("bad account accepted: %v", e)
	}
	if s.Status().Configured {
		t.Fatal("failed configuration was saved")
	}
}

func TestFolderVideoCanBeExcludedWithoutDeletingEitherReplica(t *testing.T) {
	ctx := context.Background()
	remote := t.TempDir()
	a, ar := folderFixture(t)
	b, br := folderFixture(t)
	const dir = "courses/study/"
	for file, data := range map[string]string{"course.json": `{"id":"local-pilot","title":"Study"}`, "day/video.mp4": "first video", "day/transcript.srt": "captions", "day/slides.pptx": "slides", "day/canvas.json": "canvas", "day/audio.m4a": "audio"} {
		writeFolderTest(t, ar, dir+file, data)
	}
	configureTest(t, a, remote)
	setVideo := func(on bool) Settings {
		t.Helper()
		in := Settings{Kind: "folder", LocalFolder: remote, CourseIDs: []string{"local-pilot"}, Media: true, Video: &on}
		s, err := b.Configure(ctx, in)
		if err != nil || s.Video == nil || *s.Video != on {
			t.Fatal("video setting", s, err)
		}
		return in
	}
	runFolderTest(t, a)
	off := setVideo(false)
	runFolderTest(t, b)
	video := filepath.Join(br, dir, "day/video.mp4")
	if _, err := os.Stat(video); !os.IsNotExist(err) {
		t.Fatal("received excluded recording", err)
	}
	for _, file := range []string{"transcript.srt", "slides.pptx", "canvas.json", "audio.m4a"} {
		if _, err := os.Stat(filepath.Join(br, dir, "day", file)); err != nil {
			t.Fatal(file, err)
		}
	}
	setVideo(true)
	runFolderTest(t, b)
	setVideo(false)
	writeFolderTest(t, ar, dir+"day/video.mp4", "updated recording")
	runFolderTest(t, a)
	runFolderTest(t, b)
	read := func(name string) string {
		t.Helper()
		v, e := os.ReadFile(name)
		if e != nil {
			t.Fatal(e)
		}
		return string(v)
	}
	if read(video) != "first video" || read(filepath.Join(ar, dir, "day/video.mp4")) != "updated recording" {
		t.Fatal("excluded video changed")
	}
	preview, err := b.FolderPreview(ctx, off)
	if err != nil || preview["local_video_bytes"] != int64(len("first video")) || preview["local_audio_bytes"] != int64(len("audio")) || preview["local_document_bytes"].(int64) <= int64(len("slides")) {
		t.Fatal(preview, err)
	}
	setVideo(true)
	runFolderTest(t, b)
	if read(video) != "updated recording" {
		t.Fatal("did not resume from previous baseline")
	}
}

func TestFolderAudioAndVideoSelection(t *testing.T) {
	for _, audio := range []bool{false, true} {
		for _, video := range []*bool{nil, new(false), new(true)} {
			wantVideo := audio
			if video != nil {
				wantVideo = *video
			}
			for path, want := range map[string]bool{"note.md": true, "audio.m4a": audio, "recording.mp4": wantVideo, "other.AVI": wantVideo} {
				if got := includeFolderFile(path, audio, video); got != want {
					t.Errorf("audio %v video %v %s = %v", audio, wantVideo, path, got)
				}
			}
		}
	}
}

func TestFolderVideoOptOutAcrossDeleteEditAndResume(t *testing.T) {
	remote := t.TempDir()
	a, ar := folderFixture(t)
	b, br := folderFixture(t)
	const dir = "courses/study/"
	writeFolderTest(t, ar, dir+"course.json", `{"id":"local-pilot","title":"Study"}`)
	for _, file := range []string{"removed.mp4", "edited.mp4"} {
		writeFolderTest(t, ar, dir+file, "original")
	}
	configureTest(t, a, remote)
	configureTest(t, b, remote)
	runFolderTest(t, a)
	runFolderTest(t, b)
	video := func(on bool) {
		t.Helper()
		_, err := b.Configure(t.Context(), Settings{Kind: "folder", LocalFolder: remote, CourseIDs: []string{"local-pilot"}, Media: true, Video: &on})
		if err != nil {
			t.Fatal(err)
		}
	}
	read := func(path string) string {
		t.Helper()
		b, err := os.ReadFile(path)
		if err != nil {
			t.Fatal(err)
		}
		return string(b)
	}
	video(false)
	if err := os.Remove(filepath.Join(ar, dir, "removed.mp4")); err != nil {
		t.Fatal(err)
	}
	writeFolderTest(t, ar, dir+"edited.mp4", "remote edit")
	writeFolderTest(t, ar, dir+"note.md", "still synced")
	writeFolderTest(t, br, dir+"edited.mp4", "local edit")
	writeFolderTest(t, br, dir+"new.mp4", "local new")
	runFolderTest(t, a)
	runFolderTest(t, b)
	runFolderTest(t, a)
	for path, want := range map[string]string{"removed.mp4": "original", "edited.mp4": "local edit", "new.mp4": "local new", "note.md": "still synced"} {
		if got := read(filepath.Join(br, dir, path)); got != want {
			t.Fatal(path, got)
		}
	}
	if _, err := os.Stat(filepath.Join(ar, dir, "new.mp4")); !os.IsNotExist(err) {
		t.Fatal("excluded addition was published", err)
	}
	if got := read(filepath.Join(ar, dir, "edited.mp4")); got != "remote edit" {
		t.Fatal(got)
	}
	bases, err := filepath.Glob(filepath.Join(b.Roots.Data, "folder-base-*.json"))
	if err != nil || len(bases) != 1 {
		t.Fatal(bases, err)
	}
	var disk folderBase
	if err = json.Unmarshal([]byte(read(bases[0])), &disk); err != nil {
		t.Fatal(err)
	}
	entries := map[string]Entry{}
	for p, v := range disk.Files {
		entries[p] = v.Entry
	}
	if !reflect.DeepEqual(entries, b.cfg.Base) || b.Status().Files != len(entries) || entries["library/"+dir+"removed.mp4"].Hash == "" {
		t.Fatal("excluded baseline differs", entries, b.cfg.Base)
	}
	video(true)
	runFolderTest(t, b)
	runFolderTest(t, a)
	runFolderTest(t, b)
	for _, root := range []string{ar, br} {
		if _, err := os.Stat(filepath.Join(root, dir, "removed.mp4")); !os.IsNotExist(err) {
			t.Fatal("deletion did not resume", err)
		}
		if got := read(filepath.Join(root, dir, "new.mp4")); got != "local new" {
			t.Fatal(got)
		}
	}
	recoveryPath := func(root, folder, file, content string) string {
		sum := sha256.Sum256([]byte(content))
		return filepath.Join(root, folder, fmt.Sprintf("folder-%x", sum[:6]), "library", dir, file)
	}
	if got := read(recoveryPath(br, TrashDir, "removed.mp4", "original")); got != "original" {
		t.Fatal(got)
	}
	winner := read(filepath.Join(br, dir, "edited.mp4"))
	if winner != read(filepath.Join(ar, dir, "edited.mp4")) {
		t.Fatal("edit did not converge")
	}
	loser, losingRoot := "local edit", br
	if winner == "local edit" {
		loser, losingRoot = "remote edit", ar
	} else if winner != "remote edit" {
		t.Fatal(winner)
	}
	if got := read(recoveryPath(losingRoot, TrashDir, "edited.mp4", loser)); got != loser {
		t.Fatal("overwritten original", got)
	}
	if got := read(recoveryPath(br, ConflictDir, "edited.mp4", loser)); got != loser {
		t.Fatal("conflict copy", got)
	}
}

func TestFolderVideoDefaultsAndStoredSettings(t *testing.T) {
	s, _ := folderFixture(t)
	in := Settings{Kind: "folder", LocalFolder: t.TempDir(), CourseIDs: []string{"pilot"}, Media: true}
	for _, want := range []bool{false, true, false} {
		got, err := s.Configure(t.Context(), in)
		if err != nil || got.Video == nil || *got.Video != want {
			t.Fatalf("settings: %+v %v", got, err)
		}
		s = &Service{Roots: s.Roots}
		if *s.folderVideo(nil) != want {
			t.Fatalf("lost saved video %v", want)
		}
		in.Video = new(!want)
	}
	s.mu.Lock()
	s.cfg.Media = true
	s.cfg.Video = nil
	s.mu.Unlock()
	if !*s.folderVideo(nil) || *s.folderVideo(new(false)) {
		t.Fatal("legacy media or explicit opt-out lost")
	}
}
