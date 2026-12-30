package displayprofile

import (
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
)

func TestReadLocalChecksSelectionAndProfileName(t *testing.T) {
	base := t.TempDir()
	p := Default()
	p.UpdatedAt = AdoptedVersion
	body, err := json.Marshal(p)
	if err != nil {
		t.Fatal(err)
	}
	staged := filepath.Join(base, "digest")
	if err := os.WriteFile(staged, body, 0600); err != nil {
		t.Fatal(err)
	}
	if _, _, err := ReadLocal(staged, Document); err != nil {
		t.Fatal(err)
	}
	if _, _, err := ReadLocal(base+"/../"+filepath.Base(base)+"/digest", Document); err == nil {
		t.Fatal("accepted traversal")
	}
	if _, _, err := ReadLocal(staged, "../profile.json"); err == nil {
		t.Fatal("accepted invalid logical name")
	}
	link := filepath.Join(t.TempDir(), "alias")
	if err := os.Symlink(base, link); err != nil {
		t.Skip(err)
	}
	if _, _, err := ReadLocal(filepath.Join(link, "digest"), Document); err == nil {
		t.Fatal("read through linked directory")
	}
}
