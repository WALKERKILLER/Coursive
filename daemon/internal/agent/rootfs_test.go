package agent

import (
	"archive/tar"
	"bytes"
	"crypto/sha256"
	"fmt"
	"os"
	"path/filepath"
	"testing"
)

func TestUnpack(t *testing.T) {
	b := tarball(t, []tarEntry{
		{name: "./", typ: tar.TypeDir, mode: 0o755},
		{name: "./usr/bin/", typ: tar.TypeDir, mode: 0o755},
		{name: "./usr/bin/tool", typ: tar.TypeReg, mode: 0o755, body: "#!/bin/sh\n"},
		{name: "./usr/bin/same", typ: tar.TypeLink, link: "./usr/bin/tool"},
		{name: "./bin", typ: tar.TypeSymlink, link: "usr/bin"},
		{name: "./etc/alternatives/awk", typ: tar.TypeSymlink, link: "/usr/bin/mawk"},
		{name: "./var/lib/up", typ: tar.TypeSymlink, link: "../../../run"},
		{name: "./dev/null", typ: tar.TypeChar},
	})
	dir := t.TempDir()
	sum := fmt.Sprintf("%x", sha256.Sum256(b))
	var seen int64
	if err := UnpackRootfs(bytes.NewReader(b), dir, sum, func(n int64) { seen = n }); err != nil {
		t.Fatal(err)
	}
	fi, err := os.Stat(filepath.Join(dir, "usr/bin/tool"))
	if err != nil || fi.Mode().Perm() != 0o755 {
		t.Fatalf("tool = %v, %v", fi, err)
	}
	if got, _ := os.ReadFile(filepath.Join(dir, "usr/bin/same")); string(got) != "#!/bin/sh\n" {
		t.Fatalf("hard link copy = %q", got)
	}
	if l, _ := os.Readlink(filepath.Join(dir, "bin")); l != "usr/bin" {
		t.Fatalf("symlink = %q", l)
	}
	// Ubuntu's alternatives point at absolute guest paths.
	if l, _ := os.Readlink(filepath.Join(dir, "etc/alternatives/awk")); l != "/usr/bin/mawk" {
		t.Fatalf("guest symlink = %q", l)
	}
	if seen != int64(len(b)) {
		t.Fatalf("progress %d of %d", seen, len(b))
	}
}

func TestUnpackRejects(t *testing.T) {
	good := tarball(t, []tarEntry{{name: "a", typ: tar.TypeReg, mode: 0o644, body: "x"}})
	if err := UnpackRootfs(bytes.NewReader(good), t.TempDir(), "00", nil); err != ErrRootfsChecksum {
		t.Fatalf("checksum: %v", err)
	}
	for name, es := range map[string][]tarEntry{
		"dotdot": {{name: "../evil", typ: tar.TypeReg, mode: 0o644, body: "x"}},
		"through link": {
			{name: "out", typ: tar.TypeSymlink, link: "/tmp"},
			{name: "out/evil", typ: tar.TypeReg, mode: 0o644, body: "x"},
		},
		"link target": {{name: "h", typ: tar.TypeLink, link: "../../etc/passwd"}},
	} {
		b := tarball(t, es)
		if err := UnpackRootfs(bytes.NewReader(b), t.TempDir(), "", nil); err == nil {
			t.Errorf("%s: accepted", name)
		}
	}
}
