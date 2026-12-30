package vault

import (
	"archive/tar"
	"archive/zip"
	"bytes"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

type archiveEntry struct {
	name, body, link string
	kind             byte
}

func testTar(t *testing.T, entries ...archiveEntry) []byte {
	t.Helper()
	var buf bytes.Buffer
	w := tar.NewWriter(&buf)
	for _, e := range entries {
		h := tar.Header{Name: e.name, Typeflag: e.kind, Mode: 0o755, Linkname: e.link, Size: int64(len(e.body))}
		if err := w.WriteHeader(&h); err != nil {
			t.Fatal(err)
		}
		if _, err := w.Write([]byte(e.body)); err != nil {
			t.Fatal(err)
		}
	}
	if err := w.Close(); err != nil {
		t.Fatal(err)
	}
	return buf.Bytes()
}

func testZip(t *testing.T, entries ...archiveEntry) *zip.Reader {
	t.Helper()
	var buf bytes.Buffer
	w := zip.NewWriter(&buf)
	for _, e := range entries {
		h := zip.FileHeader{Name: e.name, Method: zip.Deflate}
		if e.kind == tar.TypeSymlink {
			h.SetMode(os.ModeSymlink | 0o777)
			e.body = e.link
		}
		f, err := w.CreateHeader(&h)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := f.Write([]byte(e.body)); err != nil {
			t.Fatal(err)
		}
	}
	if err := w.Close(); err != nil {
		t.Fatal(err)
	}
	z, err := zip.NewReader(bytes.NewReader(buf.Bytes()), int64(buf.Len()))
	if err != nil && !errors.Is(err, zip.ErrInsecurePath) {
		t.Fatal(err)
	}
	return z
}

func TestArchiveRejectsTraversalBeforeCleaningOrFiltering(t *testing.T) {
	for _, name := range []string{"../../etc/passwd", "..\\evil", "a/../evil", "a\\..\\evil", "/absolute", "C:/evil",
		"release/C:/evil", "\\\\server\\share", "release/../bin/tool"} {
		t.Run(name, func(t *testing.T) {
			e := archiveEntry{name: name, body: "x"}
			opts := ExtractOptions{StripComponents: 1, Filter: func(string) bool { return false }}
			if err := ExtractZip(testZip(t, e), t.TempDir(), opts); err == nil {
				t.Fatal("ZIP accepted unsafe path")
			}
			if err := ExtractTar(bytes.NewReader(testTar(t, e)), t.TempDir(), opts); err == nil {
				t.Fatal("tar accepted unsafe path")
			}
		})
	}
	if _, err := ArchivePath("rel/\x00name", 0); err == nil {
		t.Fatal("accepted NUL byte")
	}
}

func TestArchiveLinkPolicy(t *testing.T) {
	safe := archiveEntry{name: "bin/tool", kind: tar.TypeSymlink, link: "../lib/tool"}
	for _, e := range []archiveEntry{safe, {name: "copy", kind: tar.TypeLink, link: "file"},
		{name: "fifo", kind: tar.TypeFifo}, {name: "device", kind: tar.TypeChar}, {name: "other", kind: 'Z'}} {
		if err := ExtractTar(bytes.NewReader(testTar(t, e)), t.TempDir(), ExtractOptions{}); err == nil {
			t.Errorf("accepted %q with default options", e.name)
		}
	}
	opts := ExtractOptions{AllowRelativeSymlinks: true, CopyHardlinks: true, Overwrite: true}
	if err := ExtractZip(testZip(t, safe), t.TempDir(), opts); err == nil {
		t.Fatal("ZIP accepted a symlink")
	}
	invalid := []string{"", "/etc/passwd", "../../../etc/passwd", "\\root", "C:/absolute", "..", "alias/../x"}
	for _, target := range invalid {
		e := archiveEntry{name: "bin/link", kind: tar.TypeSymlink, link: target}
		if err := ExtractTar(bytes.NewReader(testTar(t, e)), t.TempDir(), opts); err == nil {
			t.Errorf("accepted link to %q", target)
		}
	}
	for _, target := range []string{"/tmp", "real"} {
		dir := t.TempDir()
		link := archiveEntry{name: "out", kind: tar.TypeSymlink, link: target}
		data := testTar(t, link, archiveEntry{name: "out/evil", body: "x"})
		if err := ExtractTar(bytes.NewReader(data), dir, opts); err == nil {
			t.Errorf("wrote under link to %q", target)
		}
		if _, err := os.Stat(filepath.Join(dir, "real", "evil")); !errors.Is(err, os.ErrNotExist) {
			t.Error("wrote through in-tree symlink")
		}
	}
}

func TestArchiveRefusesPreexistingSymlinkParent(t *testing.T) {
	dir, outside := t.TempDir(), t.TempDir()
	root, err := os.OpenRoot(dir)
	if err != nil {
		t.Fatal(err)
	}
	defer root.Close()
	if err := root.Symlink(outside, "out"); err != nil {
		t.Fatal(err)
	}
	e := archiveEntry{name: "out/evil", body: "x"}
	if err := ExtractZip(testZip(t, e), dir, ExtractOptions{Overwrite: true}); err == nil {
		t.Fatal("ZIP accepted preexisting symlink")
	}
	if err := ExtractTar(bytes.NewReader(testTar(t, e)), dir, ExtractOptions{}); err == nil {
		t.Fatal("tar accepted preexisting symlink")
	}
	if entries, err := os.ReadDir(outside); err != nil || len(entries) != 0 {
		t.Fatal("outside directory changed", entries, err)
	}
}

func TestArchiveCopiesOnlyRegularHardlinkTargetsWithinBudget(t *testing.T) {
	copyEntry := archiveEntry{name: "copy", kind: tar.TypeLink, link: "tool"}
	original := archiveEntry{name: "tool", body: "1234"}
	opts := ExtractOptions{AllowRelativeSymlinks: true, CopyHardlinks: true, MaxTotalBytes: 8}
	dir := t.TempDir()
	data := testTar(t, copyEntry, original)
	if err := ExtractTar(bytes.NewReader(data), dir, opts); err != nil {
		t.Fatal(err)
	}
	if b, err := os.ReadFile(filepath.Join(dir, "copy")); err != nil || string(b) != "1234" {
		t.Fatalf("hardlink copy = %q, %v", b, err)
	}
	opts.MaxTotalBytes--
	if err := ExtractTar(bytes.NewReader(data), t.TempDir(), opts); !errors.Is(err, ErrArchiveSize) {
		t.Fatal("copy not charged to archive", err)
	}
	for _, target := range []archiveEntry{
		{name: "tool", kind: tar.TypeSymlink, link: "copy"},
		{name: "tool", kind: tar.TypeDir},
	} {
		if err := ExtractTar(bytes.NewReader(testTar(t, copyEntry, target)), t.TempDir(), opts); err == nil {
			t.Fatalf("copied non-regular target %v", target)
		}
	}
}

func TestArchiveSizeAndCountLimits(t *testing.T) {
	a, b := archiveEntry{name: "a", body: "1234"}, archiveEntry{name: "b", body: "5678"}
	for _, test := range []struct {
		opts  ExtractOptions
		valid bool
	}{
		{ExtractOptions{MaxFileBytes: 3}, false},
		{ExtractOptions{MaxTotalBytes: 7}, false},
		{ExtractOptions{MaxEntries: 1}, false},
		{ExtractOptions{MaxFileBytes: 4, MaxTotalBytes: 8, MaxEntries: 2}, true},
	} {
		for _, err := range []error{
			ExtractTar(bytes.NewReader(testTar(t, a, b)), t.TempDir(), test.opts),
			ExtractZip(testZip(t, a, b), t.TempDir(), test.opts),
		} {
			if (err == nil) != test.valid {
				t.Errorf("limits %+v: %v", test.opts, err)
			}
		}
	}
}

func TestArchiveRefusesUnderreportedSizes(t *testing.T) {
	for _, opts := range []ExtractOptions{{MaxFileBytes: 4}, {MaxTotalBytes: 4}} {
		// The central directory advertises one byte for a much larger stream.
		z := testZip(t, archiveEntry{name: "big", body: strings.Repeat("a", 65536)})
		z.File[0].UncompressedSize64 = 1
		if err := ExtractZip(z, t.TempDir(), opts); err == nil {
			t.Fatal("accepted underreported ZIP size")
		}
		// Bytes past Size in the same tar block would normally be skipped as padding.
		data := testTar(t, archiveEntry{name: "big", body: "a"})
		copy(data[513:], "more data")
		if err := ExtractTar(bytes.NewReader(data), t.TempDir(), opts); err == nil {
			t.Fatal("accepted data hidden in tar padding")
		}
		// Exercise the copy limit independently of either decoder's size checks.
		x, err := openExtractor(t.TempDir(), opts)
		if err != nil {
			t.Fatal(err)
		}
		err = x.file("big", 0o644, 1, strings.NewReader("123456789"))
		x.root.Close()
		if !errors.Is(err, ErrArchiveSize) {
			t.Fatalf("actual bytes not bounded: %v", err)
		}
	}
}

func TestArchiveFilterAndExclusiveCreation(t *testing.T) {
	dir := t.TempDir()
	opts := ExtractOptions{StripComponents: 1, Filter: func(rel string) bool { return strings.HasPrefix(rel, "bin/") }}
	z := testZip(t, archiveEntry{name: "top/include/h"}, archiveEntry{name: "top/bin/tool", body: "ok"})
	if err := ExtractZip(z, dir, opts); err != nil {
		t.Fatal(err)
	}
	if b, err := os.ReadFile(filepath.Join(dir, "bin", "tool")); err != nil || string(b) != "ok" {
		t.Fatalf("tool = %q, %v", b, err)
	}
	if _, err := os.Stat(filepath.Join(dir, "include")); !errors.Is(err, os.ErrNotExist) {
		t.Fatal("extracted filtered folder")
	}
	if err := ExtractZip(z, dir, opts); !errors.Is(err, os.ErrExist) {
		t.Fatal("existing file was not protected", err)
	}
}

func TestArchiveOverwriteUpdatesModesWithoutRootChmod(t *testing.T) {
	dir := t.TempDir()
	first := testTar(t,
		archiveEntry{name: "etc", kind: tar.TypeDir},
		archiveEntry{name: "etc/run.sh", body: "#!/bin/sh\n"},
	)
	if err := ExtractTar(bytes.NewReader(first), dir, ExtractOptions{Overwrite: true}); err != nil {
		t.Fatal(err)
	}
	if err := os.Chmod(filepath.Join(dir, "etc"), 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.Chmod(filepath.Join(dir, "etc", "run.sh"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := ExtractTar(bytes.NewReader(first), dir, ExtractOptions{Overwrite: true}); err != nil {
		t.Fatal(err)
	}
	if fi, err := os.Lstat(filepath.Join(dir, "etc")); err != nil || fi.Mode().Perm()&0o755 != 0o755 {
		t.Fatalf("dir mode = %v, %v", fi, err)
	}
	if fi, err := os.Lstat(filepath.Join(dir, "etc", "run.sh")); err != nil || fi.Mode().Perm()&0o755 != 0o755 {
		t.Fatalf("file mode = %v, %v", fi, err)
	}
}
