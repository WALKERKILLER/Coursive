package datasync

import (
	"context"
	"io"
	"net/http"
	"strings"
	"testing"
	"testing/synctest"
	"time"
)

func TestFolderResumeRechecksAutoAtTransferAdmission(t *testing.T) {
	s, root := folderFixture(t)
	writeFolderTest(t, root, "courses/pilot/course.json", `{"id":"pilot"}`)
	if _, err := s.Configure(t.Context(), Settings{
		Kind: "folder", LocalFolder: t.TempDir(), CourseIDs: []string{"pilot"}, Auto: true,
	}); err != nil {
		t.Fatal(err)
	}
	s.SetAuto(false)
	if r, err := s.SyncFolderOnResume(t.Context()); err != nil || r.At != 0 || s.Status().Last != nil {
		t.Fatalf("disabled resume started a round: %+v, %v", r, err)
	}
}

func TestPendingAutomaticSyncStopsWhenSettingsChange(t *testing.T) {
	for _, action := range []string{"disable", "disable and enable", "disconnect", "change destination"} {
		t.Run(action, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				s, root := folderFixture(t)
				first := t.TempDir()
				in := Settings{Kind: "folder", LocalFolder: first, CourseIDs: []string{"pilot"}, Auto: true}
				writeFolderTest(t, root, "courses/pilot/course.json", `{"id":"pilot"}`)
				writeFolderTest(t, root, "courses/pilot/note.md", "a local edit")
				configure := func() {
					t.Helper()
					if _, err := s.Configure(t.Context(), in); err != nil {
						t.Fatal(err)
					}
				}
				configure()
				s.Soon(t.Context())
				switch action {
				case "disable":
					s.SetAuto(false)
				case "disable and enable":
					s.SetAuto(false)
					s.SetAuto(true)
				case "disconnect":
					if err := s.Disconnect(); err != nil {
						t.Fatal(err)
					}
				case "change destination":
					in.LocalFolder = t.TempDir()
					configure()
				}
				time.Sleep(3 * time.Second)
				synctest.Wait()
				if st := s.Status(); st.Last != nil {
					t.Fatalf("a canceled timer ran a sync: %+v", st.Last)
				}
				if action == "disconnect" {
					configure()
				}
				if r, err := s.Sync(t.Context()); err != nil || r.Uploaded == 0 {
					t.Fatalf("manual sync did not publish the local edit: %+v, %v", r, err)
				}
			})
		})
	}
}

func TestAutomaticSyncCoalescesLocalChanges(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		s, root := folderFixture(t)
		writeFolderTest(t, root, "courses/pilot/course.json", `{"id":"pilot"}`)
		writeFolderTest(t, root, "courses/pilot/note.md", "first")
		if _, err := s.Configure(t.Context(), Settings{
			Kind: "folder", LocalFolder: t.TempDir(), CourseIDs: []string{"pilot"}, Auto: true,
		}); err != nil {
			t.Fatal(err)
		}
		s.Soon(t.Context())
		time.Sleep(time.Second)
		writeFolderTest(t, root, "courses/pilot/note.md", "latest")
		s.Soon(t.Context())
		time.Sleep(1500 * time.Millisecond)
		synctest.Wait()
		if st := s.Status(); st.Last != nil {
			t.Fatal("a superseded timer started a round")
		}
		time.Sleep(time.Second)
		synctest.Wait()
		if st := s.Status(); st.Last == nil || st.Last.Uploaded == 0 {
			t.Fatalf("the latest timer failed to sync: %+v", st)
		}
	})
}

func TestBusyAutomaticSyncKeepsThePendingLocalEdit(t *testing.T) {
	for _, action := range []string{"retry", "disable after contention"} {
		t.Run(action, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				s, root := folderFixture(t)
				writeFolderTest(t, root, "courses/pilot/course.json", `{"id":"pilot"}`)
				if _, err := s.Configure(t.Context(), Settings{
					Kind: "folder", LocalFolder: t.TempDir(), CourseIDs: []string{"pilot"}, Auto: true,
				}); err != nil {
					t.Fatal(err)
				}
				s.Soon(t.Context())
				if err := s.WithLibraryWrite(func() error {
					time.Sleep(3 * time.Second)
					synctest.Wait()
					return nil
				}); err != nil {
					t.Fatal(err)
				}
				if s.Status().Last != nil {
					t.Fatal("automatic sync ran during a library write")
				}
				if action != "retry" {
					s.SetAuto(false)
				}
				time.Sleep(5 * time.Second)
				synctest.Wait()
				last := s.Status().Last
				if action == "retry" && (last == nil || last.Uploaded != 1) {
					t.Fatalf("busy transfer dropped the pending local edit: %+v", last)
				}
				if action != "retry" && last != nil {
					t.Fatalf("a disabled retry started a round: %+v", last)
				}
			})
		})
	}
}

func TestBusyPeriodicPollLeavesWebDAVRoundDue(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		d := newDevice(t)
		d.cfg = config{URL: "http://sync.example/dav/", Folder: "Coursive", Auto: true}
		d.loaded = true
		d.HC = &http.Client{Transport: webdavRoundTrip(func(req *http.Request) (*http.Response, error) {
			body := `{"format":"coursive-sync","version":1,"files":{}}`
			return &http.Response{StatusCode: http.StatusOK, Body: io.NopCloser(strings.NewReader(body)), Header: make(http.Header), Request: req}, nil
		})}
		ctx, cancel := context.WithCancel(t.Context())
		defer cancel()
		go d.Run(ctx)
		if err := d.WithLibraryWrite(func() error {
			time.Sleep(21 * time.Second)
			synctest.Wait()
			return nil
		}); err != nil {
			t.Fatal(err)
		}
		if st := d.Status(); st.Last != nil {
			t.Fatal("automatic sync ran before the previous operation settled")
		}
		time.Sleep(5 * time.Second)
		synctest.Wait()
		if st := d.Status(); st.Last == nil || st.Last.Error != "" {
			t.Fatalf("busy poll deferred the due WebDAV round: %+v", st.Last)
		}
	})
}
