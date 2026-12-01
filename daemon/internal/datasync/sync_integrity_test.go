package datasync

import (
	"context"
	"crypto/sha256"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

func remoteEntry(body string) Entry {
	return Entry{Size: int64(len(body)), Hash: fmt.Sprintf("%x", sha256.Sum256([]byte(body)))}
}

// Count attempted replacements, including requests the server would reject.
func remoteForIntegrityTest(t *testing.T, body string, status int) (*Client, *atomic.Int32) {
	t.Helper()
	var writes atomic.Int32
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodGet {
			w.WriteHeader(status)
			io.WriteString(w, body)
			return
		}
		writes.Add(1)
		w.WriteHeader(http.StatusCreated)
	}))
	t.Cleanup(server.Close)
	base, err := url.Parse(server.URL)
	if err != nil {
		t.Fatal(err)
	}
	return &Client{Base: base, HC: server.Client()}, &writes
}

func TestConflictCannotReplaceUnpreservedData(t *testing.T) {
	const logPath = "data/agent/sessions/session.jsonl"
	const mine = "local\n"
	const theirs = "remote\n"
	for _, tc := range []struct {
		name, path, local, remote string
		entry                     Entry
	}{
		{"large remote recovery copy", "library/notes/file", mine, theirs, Entry{Size: 64 << 20}},
		{"large remote log", logPath, mine, theirs, Entry{Size: 64<<20 + 1}},
		{"truncated remote log", logPath, mine, theirs, remoteEntry(theirs + "last\n")},
		{"wrong remote log hash", logPath, mine, theirs, remoteEntry("broken\n")},
		{"long local log line", logPath, "start\n" + strings.Repeat("x", 16<<20) + "\nend\n", theirs, remoteEntry(theirs)},
	} {
		t.Run(tc.name, func(t *testing.T) {
			d := newDevice(t)
			d.write(t, tc.path, tc.local, 0)
			c, writes := remoteForIntegrityTest(t, tc.remote, 200)
			result := d.apply(t.Context(), c, op{opConflict, tc.path, tc.entry}, File{ModTime: time.Now()}, t.TempDir(), t.TempDir())
			if result.err == nil || writes.Load() != 0 || d.read(tc.path) != tc.local {
				t.Fatalf("error=%v, remote mutations=%d, local retained=%t", result.err, writes.Load(), d.read(tc.path) == tc.local)
			}
		})
	}
}

func TestPersonalStateRequiresVerifiedRemote(t *testing.T) {
	for _, tc := range []struct {
		name   string
		status int
		body   string
	}{
		{"missing", 404, ""}, {"short", 200, "{}"}, {"wrong hash", 200, "[0]"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			d := newDevice(t)
			d.State = func(context.Context) ([]byte, error) { return []byte("local"), nil }
			merges := 0
			d.MergeState = func(context.Context, []byte) (bool, error) { merges++; return true, nil }
			c, writes := remoteForIntegrityTest(t, tc.body, tc.status)
			entry := remoteEntry("[1]")
			manifest := remoteManifest{State: &entry}
			cursor, published, changed, err := d.syncState(t.Context(), c, &manifest, "previous")
			if err == nil || cursor != "previous" || published || changed || merges != 0 || writes.Load() != 0 || *manifest.State != entry {
				t.Fatalf("error=%v cursor=%s published=%t changed=%t merges=%d writes=%d", err, cursor, published, changed, merges, writes.Load())
			}
		})
	}
}

func TestDamagedRemoteLogRetriesWithoutBlockingOtherFiles(t *testing.T) {
	srv := davServer(t)
	a, b := newDevice(t), newDevice(t)
	connect(t, a, srv.URL, false)
	connect(t, b, srv.URL, false)
	const log = "data/agent/sessions/session.jsonl"
	const note = "library/notes/independent.md"
	const shared = "{\"start\":1}\n"
	const left = shared + "{\"left\":2}\n"
	const right = shared + "{\"right\":3}\n"
	a.write(t, log, shared, time.Hour)
	a.sync(t)
	b.sync(t)
	a.write(t, log, left, time.Minute)
	a.sync(t)
	b.write(t, log, right, 0)
	b.write(t, note, "independent", 0)
	client, err := a.client(srv.URL+"/dav", "Coursive/备份", "me", "secret")
	if err != nil {
		t.Fatal(err)
	}
	replaceBody := func(body string) {
		t.Helper()
		_, err := client.Put(t.Context(), remotePath(log), func() (io.ReadCloser, int64, error) {
			return io.NopCloser(strings.NewReader(body)), int64(len(body)), nil
		}, "")
		if err != nil {
			t.Fatal(err)
		}
	}
	replaceBody(shared)
	failed := b.sync(t)
	if len(failed.Errors) != 1 || failed.Uploaded != 1 || b.read(log) != right {
		t.Fatalf("damaged log: %+v", failed)
	}
	replaceBody(left)
	retried := b.sync(t)
	if len(retried.Errors) != 0 || retried.Conflicts != 1 {
		t.Fatalf("retry: %+v", retried)
	}
	a.sync(t)
	if a.read(log) != right+"{\"left\":2}\n" || a.read(log) != b.read(log) || a.read(note) != "independent" {
		t.Fatal("peers did not converge with both log tails and the independent file")
	}
}
