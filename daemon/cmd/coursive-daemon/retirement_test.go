package main

import (
	"os"
	"os/exec"
	"path/filepath"
	"testing"
)

func TestStartupRetiresNotionCredential(t *testing.T) {
	if root := os.Getenv("COURSIVE_TEST_RETIREMENT_ROOT"); root != "" {
		if err := run(filepath.Join(root, "data"), filepath.Join(root, "library"), "127.0.0.1:0", "", "", true); err != nil {
			t.Fatal(err)
		}
		return
	}
	root := t.TempDir()
	data := filepath.Join(root, "data")
	if err := os.Mkdir(data, 0700); err != nil {
		t.Fatal(err)
	}
	retired := filepath.Join(data, "notion.json")
	neighbor := filepath.Join(data, "keep.json")
	if err := os.WriteFile(neighbor, []byte("untouched"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(retired, []byte("retired fixture"), 0600); err != nil {
		t.Fatal(err)
	}
	start := func() {
		t.Helper()
		// A closed parent pipe asks the real startup path to stop after initialization.
		cmd := exec.CommandContext(t.Context(), os.Args[0], "-test.run=^TestStartupRetiresNotionCredential$")
		cmd.Env = append(os.Environ(), "COURSIVE_TEST_RETIREMENT_ROOT="+root)
		if err := cmd.Run(); err != nil {
			t.Fatal(err)
		}
		if _, err := os.Lstat(retired); !os.IsNotExist(err) {
			t.Fatalf("credential still present: %v", err)
		}
		if b, err := os.ReadFile(neighbor); err != nil || string(b) != "untouched" {
			t.Fatalf("neighbor changed: %v", err)
		}
	}
	start()
	start()
	if err := os.Symlink(neighbor, retired); err == nil {
		start()
	}
}
