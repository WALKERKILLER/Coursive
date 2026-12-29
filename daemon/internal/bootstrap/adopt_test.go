package bootstrap

import (
	"errors"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/walkerkiller/coursive/daemon/internal/datasync"
	"github.com/walkerkiller/coursive/daemon/internal/spaces"
)

func TestJoinDrainsAndRecoversOriginal(t *testing.T) {
	for _, fail := range []bool{false, true} {
		name := "install"
		if fail {
			name = "rollback"
		}
		t.Run(name, func(t *testing.T) {
			parent := t.TempDir()
			root := filepath.Join(parent, "live")
			h := testHost(t, root)
			prior := h.status().LibraryID
			if err := os.WriteFile(h.connection(), []byte(`{"kind":"original"}`), 0600); err != nil {
				t.Fatal(err)
			}
			// A name left by an earlier join must not block this one.
			if err := os.Mkdir(h.prior(), 0700); err != nil {
				t.Fatal(err)
			}
			stage, err := os.MkdirTemp(parent, "stage")
			if err != nil {
				t.Fatal(err)
			}
			r, err := os.OpenRoot(stage)
			if err != nil {
				t.Fatal(err)
			}
			c, err := spaces.Initialize(r)
			r.Close()
			if err != nil {
				t.Fatal(err)
			}
			incoming := c.Snapshot().Format.LibraryID
			if err = h.adopt(datasync.Candidate{Root: stage, Automatic: true, Connect: func() error {
				if err := os.WriteFile(h.connection(), []byte(`{"kind":"joined"}`), 0600); err != nil {
					return err
				}
				if fail {
					return errors.New("fixture cannot save connection")
				}
				return nil
			}}); err != nil {
				t.Fatal(err)
			}
			state := waitStatus(t, h, "quiescing", 1)
			req := httptest.NewRequest(http.MethodPost, "/api/upgrade/"+state.Operation+"/quiesced", strings.NewReader(`{"ready":true}`))
			req.SetPathValue("id", state.Operation)
			w := httptest.NewRecorder()
			h.confirm(w, req)
			if w.Code != 200 {
				t.Fatal(w.Code)
			}
			now := waitStatus(t, h, "active", 2)
			h.wait.Wait()
			connection := "joined"
			if fail {
				connection = "original"
			}
			if b, err := os.ReadFile(h.connection()); err != nil || !strings.Contains(string(b), connection) {
				t.Fatalf("connection after %s: %s %v", name, b, err)
			}
			for _, left := range []string{stage, h.prior(), h.joinJournal()} {
				if found, err := present(left); err != nil || found {
					t.Fatalf("%s left %s behind: %v", name, filepath.Base(left), err)
				}
			}
			backups, _ := filepath.Glob(root + ".before-join-*")
			if fail {
				if now.LibraryID != prior || now.Stage != "rolled_back" {
					t.Fatal(now)
				}
			} else if now.LibraryID != incoming || len(backups) != 2 {
				t.Fatal(now, len(backups))
			}
		})
	}
}

// Each case is the state on disk when the process died during a join.
func TestJoinCrashRestoresLibraryWithItsConnection(t *testing.T) {
	const original, joined = `{"kind":"original"}`, `{"kind":"joined"}`
	for _, c := range []struct {
		name                            string
		library, prior, config, journal string
		wantLibrary, wantConfig         string
	}{
		{"before the first move", "original", "", "", original, "original", original},
		{"between the moves", "", "original", "", original, "original", original},
		{"before connecting", "joined", "original", "", original, "original", original},
		{"while connecting", "joined", "original", joined, original, "original", original},
		{"without an earlier connection", "joined", "original", joined, "none", "original", ""},
		{"after the commit", "joined", "original", joined, "", "joined", joined},
		{"after joining an archive", "joined", "original", "", "", "joined", ""},
		{"by an earlier version", "", "original", "", "", "original", ""},
	} {
		t.Run(c.name, func(t *testing.T) {
			parent := t.TempDir()
			h := &DaemonHost{root: filepath.Join(parent, "library"), opts: Options{DataDir: t.TempDir()}}
			write := func(name, text string) {
				if text == "" {
					return
				}
				if text == "none" {
					text = ""
				}
				if err := os.MkdirAll(filepath.Dir(name), 0700); err != nil {
					t.Fatal(err)
				}
				if err := os.WriteFile(name, []byte(text), 0600); err != nil {
					t.Fatal(err)
				}
			}
			write(filepath.Join(h.root, "id"), c.library)
			write(filepath.Join(h.prior(), "id"), c.prior)
			write(h.connection(), c.config)
			write(h.joinJournal(), c.journal)
			// Startup may itself be interrupted, so recovery must be repeatable.
			for range 2 {
				if err := h.recoverJoin(); err != nil {
					t.Fatal(err)
				}
				if b, err := os.ReadFile(filepath.Join(h.root, "id")); err != nil || string(b) != c.wantLibrary {
					t.Fatalf("library %q %v", b, err)
				}
				if b, err := os.ReadFile(h.connection()); string(b) != c.wantConfig || (err != nil) != (c.wantConfig == "") {
					t.Fatalf("connection %q %v", b, err)
				}
			}
			kept, _ := filepath.Glob(h.prior() + "-*")
			staged, _ := filepath.Glob(filepath.Join(parent, ".coursive-join-*"))
			if (len(kept) == 1) != (c.wantLibrary == "joined") || len(staged) != 0 {
				t.Fatal("retained copies", kept, staged)
			}
		})
	}
}
