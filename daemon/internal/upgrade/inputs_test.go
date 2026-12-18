package upgrade

import (
	"github.com/walkerkiller/coursive/daemon/internal/testfixture/v4"
	"os"
	"path/filepath"
	"testing"
)

func TestDeviceTranscriptChangedAfterStage(t *testing.T) {
	source, data := v4.Build(t), t.TempDir()
	dir := filepath.Join(data, "agent", "sessions", "nested")
	if err := os.MkdirAll(dir, 0700); err != nil {
		t.Fatal(err)
	}
	logPath := filepath.Join(dir, "transcript.jsonl")
	put := func(name, s string) {
		t.Helper()
		if err := os.WriteFile(name, []byte(s), 0600); err != nil {
			t.Fatal(err)
		}
	}
	body := `{"type":"session","id":"from-device","version":3}`
	put(logPath, body)
	put(filepath.Join(dir, "unrelated.json"), "unrelated")
	put(filepath.Join(data, "agent", "keys.json"), "unrelated")
	in := Inputs{DataDir: data}
	l, err := in.Stage(t.Context(), source, source, "shared-library", nil)
	if err != nil {
		t.Fatal(err)
	}
	shadow := source + ".migrating"
	t.Cleanup(func() { os.RemoveAll(shadow) })
	if l.Counts.Conversations != 2 {
		t.Fatal(l.Counts)
	}
	for _, item := range l.Inputs {
		if filepath.Base(item.Name) == "keys.json" || filepath.Base(item.Name) == "unrelated.json" {
			t.Fatal(item.Name)
		}
	}
	if _, err := Verify(t.Context(), source, shadow); err == nil {
		t.Fatal("manual verification included device input")
	}
	if _, err := in.Verify(t.Context(), source, shadow); err != nil {
		t.Fatal(err)
	}
	put(logPath, body+"\n"+`{"type":"message","id":"later"}`)
	if _, err := in.Verify(t.Context(), source, shadow); err == nil {
		t.Fatal("accepted stale transcript")
	}
	if _, err := in.Activate(t.Context(), source, nil, nil); err == nil {
		t.Fatal("activated stale transcript")
	}
	if _, err := os.Stat(source + ".v4.bak"); !os.IsNotExist(err) {
		t.Fatal("moved live source", err)
	}
	if _, err := os.Stat(filepath.Join(source, "courses")); err != nil {
		t.Fatal(err)
	}
}
