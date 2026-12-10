package datasync

import (
	"bytes"
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func TestTransfersPreserveModelChoiceBeforeAssistantStartup(t *testing.T) {
	const mac = `{"provider":"antigravity-cli","model":"mac","vision":"mac/image","persona":"portable","approval":"ask"}`
	for _, transfer := range []string{"sync", "restore"} {
		for _, local := range []string{"", `{"provider":"tablet","model":"chat","vision":"tablet/vision","persona":"old"}`} {
			t.Run(transfer+"/"+map[bool]string{true: "fresh", false: "upgrading"}[local == ""], func(t *testing.T) {
				a, _ := folderFixture(t)
				b, _ := folderFixture(t)
				writeFolderTest(t, a.Roots.Data, assistantPrefsRelative, mac)
				if local != "" {
					writeFolderTest(t, b.Roots.Data, assistantPrefsRelative, local)
					stamp := time.Unix(1600000000, 0)
					if err := os.Chtimes(filepath.Join(b.Roots.Data, assistantPrefsRelative), stamp, stamp); err != nil {
						t.Fatal(err)
					}
				}
				if transfer == "sync" {
					remote := t.TempDir()
					configureTest(t, a, remote)
					configureTest(t, b, remote)
					runFolderTest(t, a)
					runFolderTest(t, b)
				} else {
					var buf bytes.Buffer
					if err := a.Export(t.Context(), &buf, false); err != nil {
						t.Fatal(err)
					}
					p, err := b.Receive(t.Context(), &buf)
					if err != nil {
						t.Fatal(err)
					}
					if _, err := b.Restore(t.Context(), p.ID, "overwrite"); err != nil {
						t.Fatal(err)
					}
				}
				var choice map[string]any
				raw, err := os.ReadFile(filepath.Join(b.Roots.Data, "agent", "model-choice.json"))
				if err != nil || json.Unmarshal(raw, &choice) != nil {
					t.Fatal("missing device choice", err)
				}
				if choice["version"] != float64(1) {
					t.Fatal(choice)
				}
				if local == "" {
					if len(choice) != 1 {
						t.Fatal("fresh installation adopted peer model", choice)
					}
				} else if choice["provider"] != "tablet" || choice["model"] != "chat" || choice["vision"] != "tablet/vision" {
					t.Fatal(choice)
				}
				var prefs map[string]any
				if err := ReadFolderIndex(filepath.Join(b.Roots.Data, assistantPrefsRelative), &prefs); err != nil || prefs["persona"] != "portable" || prefs["approval"] != "ask" {
					t.Fatal(prefs, err)
				}
				if _, ok := b.Roots.Abs("data/agent/model-choice.json"); ok {
					t.Fatal("device choice in transfer scope")
				}
				files, err := b.Roots.ScanData()
				if err != nil {
					t.Fatal(err)
				}
				for _, f := range files {
					if f.Path == "data/agent/model-choice.json" {
						t.Fatal("exported device choice")
					}
				}
			})
		}
	}
}
