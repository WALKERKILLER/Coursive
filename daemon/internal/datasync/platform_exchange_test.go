package datasync

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/canvasfiles"
	"golang.org/x/net/webdav"
	"golang.org/x/text/unicode/norm"
)

// The Android replica uses HTTP, not a host directory path. Mirror the wire
// protocol and persistent grant using a private provider root for each test.
func tabletBridge(t *testing.T, dir string) string {
	t.Helper()
	root, err := os.OpenRoot(dir)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { root.Close() })
	transport := &LocalFolder{root}
	handler := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") != "Bearer fixture" {
			http.Error(w, "grant required", 403)
			return
		}
		p := r.URL.Query().Get("path")
		if r.URL.Path == "/list" && p == "devices" {
			names, err := transport.devices(r.Context())
			if err != nil {
				http.Error(w, err.Error(), 500)
				return
			}
			json.NewEncoder(w).Encode(names)
			return
		}
		if r.URL.Path != "/file" {
			http.NotFound(w, r)
			return
		}
		if r.Method == "PUT" {
			if r.ContentLength < 0 {
				http.Error(w, "length", 400)
				return
			}
			var err error
			if r.Header.Get("If-None-Match") == "*" {
				var data []byte
				data, err = io.ReadAll(r.Body)
				if err == nil {
					err = transport.create(r.Context(), p, data)
				}
			} else {
				err = transport.put(r.Context(), p, r.Body)
			}
			if os.IsExist(err) {
				w.WriteHeader(412)
			} else if err != nil {
				http.Error(w, err.Error(), 500)
			}
			return
		}
		f, err := transport.open(r.Context(), p)
		if err != nil {
			http.NotFound(w, r)
			return
		}
		defer f.Close()
		io.Copy(w, f)
	})
	srv := httptest.NewServer(handler)
	t.Cleanup(srv.Close)
	return srv.URL
}

func platformExchange(t *testing.T, mode string) ([3]*device, string) {
	t.Helper()
	dir := t.TempDir()
	settings := Settings{Kind: "folder", LocalFolder: dir, Video: new(false)}
	if mode == "WebDAV" {
		srv := httptest.NewServer(&webdav.Handler{FileSystem: webdav.Dir(dir), LockSystem: webdav.NewMemLS()})
		t.Cleanup(srv.Close)
		settings = Settings{Kind: "webdav", URL: srv.URL, Folder: "Exchange", Video: new(false)}
		dir = filepath.Join(dir, "Exchange")
	}
	peers := [3]*device{newDevice(t), newDevice(t), newDevice(t)}
	for i, d := range peers {
		if i == 2 && mode == "folder" {
			settings.LocalFolder = "content://fixture/tree/library"
			settings.BridgeURL = tabletBridge(t, dir)
			settings.BridgeToken = "fixture"
		}
		if _, err := d.Configure(t.Context(), settings); err != nil {
			t.Fatal(err)
		}
	}
	return peers, dir
}
func settlePeers(t *testing.T, nodes [3]*device, order []int) {
	t.Helper()
	for range 2 {
		for _, i := range order {
			nodes[i].sync(t)
		}
	}
}

func TestThreePlatformLibraryExchange(t *testing.T) {
	for _, mode := range []string{"folder", "WebDAV"} {
		for _, order := range [][]int{{0, 1, 2}, {0, 2, 1}, {1, 0, 2}, {1, 2, 0}, {2, 0, 1}, {2, 1, 0}} {
			t.Run(fmt.Sprint(mode, order), func(t *testing.T) {
				nodes, dir := platformExchange(t, mode)
				win, mac, tablet := nodes[0], nodes[1], nodes[2]
				const note = "library/notes/offline.md"
				const log = "data/agent/usage.jsonl"
				const video = "library/courses/new/lecture.mp4"
				win.write(t, note, "base", 24*time.Hour)
				win.write(t, log, "{\"id\":\"base\"}\n", time.Hour)
				win.write(t, video, "private video", 0)
				mac.write(t, "library/notes/"+norm.NFD.String("Café")+"/page.md", "from Mac", 0)
				writeFolderTest(t, mac.Roots.Library, "notes/.DS_Store", "metadata")
				writeFolderTest(t, mac.Roots.Library, "notes/._page.md", "fork")
				tablet.write(t, "data/agent/bot/memory/preferences.md", "from tablet", 0)
				win.write(t, "library/courses/new/course.json", `{"id":"new"}`, 0)
				const book = "notebooks/independent"
				const seed = `{"version":8,"layers":[],"objects":[{"id":"card","text":"base"}],"strokes":[]}`
				openBook := func(d *device) *os.Root {
					path := filepath.Join(d.Roots.Library, book)
					if err := os.MkdirAll(path, 0700); err != nil {
						t.Fatal(err)
					}
					root, err := os.OpenRoot(path)
					if err != nil {
						t.Fatal(err)
					}
					t.Cleanup(func() { root.Close() })
					return root
				}
				save := func(root *os.Root, token, body string) string {
					v, err := canvasfiles.SaveCurrent(root, token, []byte(body))
					if err != nil {
						t.Fatal(err)
					}
					return v.Token
				}
				initial := save(openBook(win), "", seed)
				settlePeers(t, nodes, order)
				// Different heights and independent ink. The newer concurrent
				// card edit is on the shorter branch.
				left, right := openBook(mac), openBook(tablet)
				tall := strings.Replace(seed, "base", "older", 1)
				head := save(left, initial, tall)
				tall = strings.Replace(tall, `"strokes":[]`, `"strokes":[{"id":"pen-m","points":[[1,2]]}]`, 1)
				save(left, head, tall)
				time.Sleep(2 * time.Millisecond)
				short := strings.NewReplacer("base", "latest", `"strokes":[]`, `"strokes":[{"id":"pen-t","points":[[3,4]]}]`).Replace(seed)
				save(right, initial, short)
				win.write(t, "library/notes/Café/new.md", "second", 0)
				for i, d := range nodes {
					d.write(t, note, fmt.Sprintf("offline-%d", i), time.Duration(3-i)*time.Hour)
					d.write(t, log, fmt.Sprintf("{\"id\":\"base\"}\n{\"id\":\"node-%d\"}\n", i), time.Hour)
				}
				settlePeers(t, nodes, order)
				var bytes string
				for i, d := range nodes {
					if d.read(note) != "offline-2" || d.read(log) != "{\"id\":\"base\"}\n{\"id\":\"node-0\"}\n{\"id\":\"node-1\"}\n{\"id\":\"node-2\"}\n" {
						t.Fatal("out-of-order merge", d.read(note), d.read(log))
					}
					if d.read("data/agent/bot/memory/preferences.md") != "from tablet" || d.read("library/courses/new/course.json") != `{"id":"new"}` {
						t.Fatal("scope")
					}
					v, err := canvasfiles.Current(openBook(d))
					if err != nil || v.Incomplete {
						t.Fatal(err)
					}
					if i > 0 && bytes != string(v.Document) {
						t.Fatal("different canvas bytes")
					}
					bytes = string(v.Document)
					for _, want := range []string{"latest", "pen-m", "pen-t"} {
						if !strings.Contains(bytes, want) {
							t.Fatalf("missing %s in %s", want, bytes)
						}
					}
					if i != 0 && d.read(video) != "<missing>" {
						t.Fatal("opt-out transferred video")
					}
					if _, err := os.Stat(filepath.Join(d.Roots.Library, ConflictDir)); !os.IsNotExist(err) {
						t.Fatal("conflict copy", err)
					}
				}
				manifest, err := os.ReadFile(filepath.Join(dir, "devices", mac.cfg.DeviceID+".json"))
				if err != nil {
					t.Fatal(err)
				}
				if strings.Contains(string(manifest), ".DS_Store") || strings.Contains(string(manifest), "._page") || !strings.Contains(string(manifest), "Café/page.md") {
					t.Fatal("nonportable paths in manifest")
				}
				if win.read("library/notes/Café/page.md") != "from Mac" {
					t.Fatal("NFD path did not arrive")
				}
				// A causally later writer with an older wall clock wins.
				win.write(t, note, "causal edit", 72*time.Hour)
				win.sync(t)
				h := sha256.Sum256([]byte("causal edit"))
				object := filepath.Join(dir, "objects", hex.EncodeToString(h[:]))
				if err := os.WriteFile(object, []byte("partial"), 0600); err != nil {
					t.Fatal(err)
				}
				if _, err := tablet.Sync(t.Context()); err == nil || tablet.read(note) != "offline-2" {
					t.Fatal("installed incomplete object", err)
				}
				if err := os.WriteFile(object, []byte("causal edit"), 0600); err != nil {
					t.Fatal(err)
				}
				if res := tablet.sync(t); res.Downloaded == 0 {
					t.Fatal("missing hot refresh count")
				}
				settlePeers(t, nodes, order)
				for _, d := range nodes {
					if d.read(note) != "causal edit" {
						t.Fatal("clock skew")
					}
				}
			})
		}
	}
}

func TestPortableLibraryNames(t *testing.T) {
	for _, name := range []string{"CON", "NUL.txt", "Aux", "PRN.md", "com1", "LPT9.doc", "a:stream", "a<b", "a>b", "a\"b", "a|b", "a?b", "a*b", "end ", "dot."} {
		if portablePath("library/notes/" + name) {
			t.Fatal(name)
		}
	}
	if validatePortableNames(map[string]bool{"library/ABC/a": true, "library/abc/b": true}) == nil {
		t.Fatal("case aliases")
	}
	a := newDevice(t)
	connect(t, a, davServer(t).URL, false)
	a.write(t, "library/notes/item.md", "old", time.Hour)
	a.sync(t)
	p, _ := a.Roots.Abs("library/notes/item.md")
	if err := os.Chmod(p, 0400); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { os.Chmod(p, 0600) })
	if err := writeFile(p, time.Time{}, func(f *os.File) error { _, err := f.WriteString("new"); return err }); err != nil {
		t.Fatal(err)
	}
	if a.read("library/notes/item.md") != "new" {
		t.Fatal("read-only replacement")
	}
}

func TestLegacyExchangeUpgradeUnion(t *testing.T) {
	for _, mode := range []string{"folder", "WebDAV"} {
		t.Run(mode, func(t *testing.T) {
			peers, dir := platformExchange(t, mode)
			d := peers[2]
			read := func(p string) []byte {
				b, err := os.ReadFile(filepath.Join(dir, p))
				if err != nil {
					t.Fatal(err)
				}
				return b
			}
			publish := func(p string, v any) {
				b, err := json.Marshal(v)
				if err != nil {
					t.Fatal(err)
				}
				writeFolderTest(t, dir, p, string(b))
			}
			var marker folderMarker
			json.Unmarshal(read("library.json"), &marker)
			marker.Version = 2
			publish("library.json", marker)
			const old = "library/notes/prior.md"
			const unseen = "library/notebooks/new/notes.md"
			const other = "library/courses/new/note.md"
			entry := func(body string, n uint64) folderEntry {
				h := sha256.Sum256([]byte(body))
				id := hex.EncodeToString(h[:])
				writeFolderTest(t, dir, "objects/"+id, body)
				return folderEntry{Entry: Entry{Hash: id, Size: int64(len(body)), MTime: 2000}, Clock: map[string]uint64{d.cfg.DeviceID: n}}
			}
			original := entry("old note", 5)
			m := folderManifest{Format: folderFormat, Version: 2, Library: marker.ID, Device: d.cfg.DeviceID, Files: map[string]folderEntry{
				old: original, other: entry("remote course", 1), "course-data/pilot/assistant/a.jsonl": entry("{\"type\":\"session\",\"id\":\"a\"}\n", 1),
				unseen: {Entry: Entry{Deleted: 10000}, Clock: map[string]uint64{d.cfg.DeviceID: 6}},
			}}
			publish("devices/"+m.Device+".json", m)
			writeFolderTest(t, d.Roots.Data, "folder-base-"+marker.ID+".json", fmt.Sprintf(`{"library":"%s","files":%s}`, marker.ID, mustJSON(t, map[string]folderEntry{old: original})))
			writeFolderTest(t, dir, "manifest.json", "legacy WebDAV single writer")
			d.write(t, old, "offline edit", 100000*time.Hour)
			d.write(t, unseen, "new notebook", time.Hour)
			saved := d.cfg
			cfg := map[string]any{}
			json.Unmarshal([]byte(mustJSON(t, saved)), &cfg)
			delete(cfg, "video")
			delete(cfg, "full_library_confirmed")
			cfg["media"] = true
			cfg["auto"] = true
			cfg["course_ids"] = []string{"pilot"}
			writeFolderTest(t, d.Roots.Data, "sync.json", mustJSON(t, cfg))
			resumed := &Service{Roots: d.Roots, Seal: d.Seal, Unseal: d.Unseal}
			st := resumed.Status()
			if st.Auto || !st.ScopeConfirmationPending || st.Video == nil || !*st.Video || resumed.DeviceID() != saved.DeviceID || st.LocalFolder != saved.LocalFolder || st.URL != saved.URL {
				t.Fatal("lost saved target or choices", st)
			}
			if mode == "folder" {
				restored, err := resumed.Configure(t.Context(), Settings{Kind: "folder", LocalFolder: st.LocalFolder, BridgeURL: saved.BridgeURL, BridgeToken: "fixture", RestoreBridge: true})
				if err != nil || restored.Auto || !restored.ScopeConfirmationPending {
					t.Fatal("bridge refresh changed consent", restored, err)
				}
			}
			resumed.runAutomaticSync(t.Context(), nil)
			if resumed.Status().Last != nil {
				t.Fatal("unconfirmed automatic sync ran")
			}
			runFolderTest(t, resumed)
			if !resumed.Status().Auto || resumed.Status().ScopeConfirmationPending {
				t.Fatal("manual sync did not restore automatic sync")
			}
			settlePeers(t, peers, []int{0, 1, 2})
			for _, node := range peers {
				if node.read(old) != "offline edit" || node.read(unseen) != "new notebook" || node.read(other) != "remote course" || !strings.Contains(node.read("data/agent/sessions/a.jsonl"), "session") {
					t.Fatal("upgrade lost local or legacy content")
				}
			}
			if string(read("manifest.json")) != "legacy WebDAV single writer" {
				t.Fatal("overwrote old namespace")
			}
			json.Unmarshal(read("library.json"), &marker)
			if marker.Version != folderVersion {
				t.Fatal("did not upgrade marker")
			}
		})
	}
}
func mustJSON(t *testing.T, v any) string {
	t.Helper()
	b, err := json.Marshal(v)
	if err != nil {
		t.Fatal(err)
	}
	return string(b)
}

func TestLegacyWebDAVOnlyFilesReachNewDevices(t *testing.T) {
	root := t.TempDir()
	srv := httptest.NewServer(&webdav.Handler{FileSystem: webdav.Dir(root), LockSystem: webdav.NewMemLS()})
	defer srv.Close()
	const note = "library/notes/old.md"
	const gone = "library/notes/deleted.md"
	const body = "remote only"
	dir := filepath.Join(root, "Exchange")
	writeFolderTest(t, dir, "files/"+note, body)
	inventory := mustJSON(t, map[string]any{"format": "coursive-sync", "version": 1, "files": map[string]Entry{
		note: {Hash: fmt.Sprintf("%x", sha256.Sum256([]byte(body))), Size: int64(len(body)), MTime: 100},
		gone: {Deleted: 200},
	}})
	writeFolderTest(t, dir, "manifest.json", inventory)
	first := newDevice(t)
	first.write(t, gone, "local only", time.Hour)
	// Restart with the old WebDAV connection and a pending save.
	writeFolderTest(t, first.Roots.Data, "sync.json", mustJSON(t, map[string]any{"kind": "webdav", "url": srv.URL, "folder": "Exchange", "auto": true, "pending_save": true}))
	old := &Service{Roots: first.Roots}
	old.runAutomaticSync(t.Context(), nil)
	if _, err := os.Stat(filepath.Join(dir, "library.json")); !os.IsNotExist(err) {
		t.Fatal("background upgrade created an exchange", err)
	}
	runFolderTest(t, old)
	other := newDevice(t)
	if _, err := other.Configure(t.Context(), Settings{URL: srv.URL, Folder: "Exchange"}); err != nil {
		t.Fatal(err)
	}
	other.sync(t)
	if other.read(note) != body || other.read(gone) != "local only" {
		t.Fatal("did not adopt the live union")
	}
	raw, err := os.ReadFile(filepath.Join(dir, "manifest.json"))
	if err != nil || string(raw) != inventory {
		t.Fatal("changed legacy inventory", err)
	}
}

// The old client uploaded files the current scope no longer carries, such as
// an interrupted download's .part.json. One leftover must not stall the upgrade.
func TestLegacyWebDAVSkipsOutOfScopeEntries(t *testing.T) {
	root := t.TempDir()
	srv := httptest.NewServer(&webdav.Handler{FileSystem: webdav.Dir(root), LockSystem: webdav.NewMemLS()})
	defer srv.Close()
	const note = "library/notes/old.md"
	const partial = "library/courses/海洋大数据原理与方法/2026-11-09第7-8节/video.mp4.part.json"
	const body = "remote only"
	dir := filepath.Join(root, "Exchange")
	writeFolderTest(t, dir, "files/"+note, body)
	inventory := mustJSON(t, map[string]any{"format": "coursive-sync", "version": 1, "files": map[string]Entry{
		note:    {Hash: fmt.Sprintf("%x", sha256.Sum256([]byte(body))), Size: int64(len(body)), MTime: 100},
		partial: {Hash: strings.Repeat("0", 64), Size: 12, MTime: 100},
	}})
	writeFolderTest(t, dir, "manifest.json", inventory)
	first := newDevice(t)
	writeFolderTest(t, first.Roots.Data, "sync.json", mustJSON(t, map[string]any{"kind": "webdav", "url": srv.URL, "folder": "Exchange", "auto": true, "pending_save": true}))
	old := &Service{Roots: first.Roots}
	runFolderTest(t, old)
	other := newDevice(t)
	if _, err := other.Configure(t.Context(), Settings{URL: srv.URL, Folder: "Exchange"}); err != nil {
		t.Fatal(err)
	}
	other.sync(t)
	if other.read(note) != body {
		t.Fatal("did not adopt the live union")
	}
	if _, err := os.Stat(filepath.Join(other.Roots.Library, "courses", "海洋大数据原理与方法")); !os.IsNotExist(err) {
		t.Fatalf("adopted a partial download: %v", err)
	}
}

func TestLegacyWebDAVRejectsNonPortableEntry(t *testing.T) {
	root := t.TempDir()
	srv := httptest.NewServer(&webdav.Handler{FileSystem: webdav.Dir(root), LockSystem: webdav.NewMemLS()})
	defer srv.Close()
	dir := filepath.Join(root, "Exchange")
	inventory := mustJSON(t, map[string]any{"format": "coursive-sync", "version": 1, "files": map[string]Entry{
		"library/../escape.md": {Hash: strings.Repeat("0", 64), Size: 3, MTime: 100},
	}})
	writeFolderTest(t, dir, "manifest.json", inventory)
	first := newDevice(t)
	writeFolderTest(t, first.Roots.Data, "sync.json", mustJSON(t, map[string]any{"kind": "webdav", "url": srv.URL, "folder": "Exchange", "auto": true, "pending_save": true}))
	old := &Service{Roots: first.Roots}
	if _, err := old.Sync(t.Context()); err == nil {
		t.Fatal("accepted a non-portable legacy path")
	}
}

// Only upload probes may be answered from the bridge's throttled index; a
// download must make the bridge look for objects another device wrote.
func TestAndroidSAFMarksUploadProbes(t *testing.T) {
	probes := map[string]string{}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method == "PUT" {
			io.Copy(io.Discard, r.Body)
			return
		}
		probes[r.URL.Query().Get("path")] = r.URL.Query().Get("probe")
		http.NotFound(w, r)
	}))
	defer srv.Close()
	d := newDevice(t)
	body := "object body"
	writeFolderTest(t, d.Roots.Data, "note.md", body)
	abs := filepath.Join(d.Roots.Data, "note.md")
	f := &folderStorage{&AndroidSAF{srv.URL, "fixture", srv.Client()}}
	h := fmt.Sprintf("%x", sha256.Sum256([]byte(body)))
	if uploaded, err := d.ensureObject(t.Context(), f, File{Abs: abs, Size: int64(len(body))}, h); err != nil || !uploaded {
		t.Fatal(uploaded, err)
	}
	if _, err := f.open(t.Context(), "objects/other"); !os.IsNotExist(err) {
		t.Fatal(err)
	}
	if probes["objects/"+h] != "1" || probes["objects/other"] != "" {
		t.Fatalf("probes %v", probes)
	}
}
