package vault

import (
	"os"
	"path/filepath"
	"testing"
)

func TestExternalSelections(t *testing.T) {
	base := t.TempDir()
	dir := filepath.Join(base, "outside library", "资料")
	root, err := CreateRoot(dir, 0755)
	if err != nil {
		t.Fatal(err)
	}
	defer root.Close()
	if err := At(root).WriteFile("slides.pdf", []byte("pdf"), 0600); err != nil {
		t.Fatal(err)
	}
	b, err := ReadExternalFile(filepath.Join(dir, "slides.pdf"))
	if err != nil || string(b) != "pdf" {
		t.Fatalf("external bytes %q: %v", b, err)
	}
	for _, raw := range []string{"", ".", "..", "a/b", "a\\b", "a\x00b", "a..b", "C:foo"} {
		if ValidSegment(raw) {
			t.Errorf("accepted segment %q", raw)
		}
	}
	for _, rel := range []string{"../slides.pdf", "..\\slides.pdf", "x/../slides.pdf", "a\x00b", "a..b"} {
		if ValidRelative(rel) {
			t.Errorf("accepted relative path %q", rel)
		}
		raw := dir + "/" + rel
		if f, err := OpenExternalFile(raw); err == nil {
			f.Close()
			t.Errorf("opened %q", raw)
		}
		if d, err := CreateRoot(raw, 0700); err == nil {
			d.Close()
			t.Errorf("created %q", raw)
		}
	}
	if _, err := ExternalPath(""); err == nil {
		t.Error("empty selection resolved to current directory")
	}
}

func TestContainmentRejectsLinkedParents(t *testing.T) {
	base, outside := t.TempDir(), t.TempDir()
	victim := filepath.Join(outside, "notes")
	if err := os.WriteFile(victim, []byte("keep"), 0600); err != nil {
		t.Fatal(err)
	}
	sub := filepath.Join(base, "sub")
	if err := os.Symlink(outside, sub); err != nil {
		t.Skip(err)
	}
	root, err := OpenExternalRoot(base)
	if err != nil {
		t.Fatal(err)
	}
	defer root.Close()
	if _, err := ReadExternalFile(filepath.Join(sub, "notes")); err == nil {
		t.Fatal("read through symlink")
	}
	if d, err := CreateRoot(filepath.Join(sub, "new"), 0700); err == nil {
		d.Close()
		t.Fatal("created through symlink")
	}
	if err := Publish(root, "sub/notes", []byte("changed")); err == nil {
		t.Fatal("published through symlink")
	}
	if err := At(root).Remove("sub/notes"); err == nil {
		t.Fatal("removed through symlink")
	}
	b, err := os.ReadFile(victim)
	if err != nil || string(b) != "keep" {
		t.Fatalf("outside file changed: %q %v", b, err)
	}
	if _, err := os.Stat(filepath.Join(outside, "new")); !os.IsNotExist(err) {
		t.Fatal("unexpected outside directory", err)
	}
}
