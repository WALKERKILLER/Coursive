package sources

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// withIcon rewrites a plugin folder's manifest to name icon.
func withIcon(t *testing.T, dir, icon string) {
	t.Helper()
	p := filepath.Join(dir, "package.json")
	b, _ := os.ReadFile(p)
	os.WriteFile(p, []byte(strings.Replace(string(b), `"title":"Fake",`, `"title":"Fake","icon":"`+icon+`",`, 1)), 0o644)
}

func TestPackageIconBecomesDataURL(t *testing.T) {
	r, _ := newRegistry(t)
	defer r.Stop()
	dir := pluginFolder(t, "bin/provider")
	os.WriteFile(filepath.Join(dir, "icon.svg"), []byte(`<svg xmlns="http://www.w3.org/2000/svg"/>`), 0o644)
	withIcon(t, dir, "icon.svg")
	pre, err := r.Preview(dir)
	if err != nil || !strings.HasPrefix(pre.Icon, "data:image/svg+xml;base64,") {
		t.Fatalf("preview icon = %.40q, %v", pre.Icon, err)
	}
	in, err := r.Install(dir)
	if err != nil || in.Icon != pre.Icon {
		t.Fatalf("installed icon differs: %v", err)
	}
	r.Load()
	if r.Plugins()[0].Icon != pre.Icon {
		t.Fatal("icon lost after reload")
	}
}

func TestBadIconsAreRefused(t *testing.T) {
	r, _ := newRegistry(t)
	defer r.Stop()
	for name, icon := range map[string]string{
		"escape":  "../icon.png",
		"absent":  "missing.png",
		"type":    "icon.gif",
		"too big": "big.png",
	} {
		t.Run(name, func(t *testing.T) {
			dir := pluginFolder(t, "bin/provider")
			os.WriteFile(filepath.Join(dir, "icon.gif"), []byte("GIF89a"), 0o644)
			os.WriteFile(filepath.Join(dir, "big.png"), make([]byte, MaxIcon+1), 0o644)
			withIcon(t, dir, icon)
			if _, err := r.Install(dir); err == nil || !strings.Contains(err.Error(), "图标") {
				t.Fatalf("want icon error, got %v", err)
			}
		})
	}
	dir := pluginFolder(t, "bin/provider")
	withIcon(t, dir, "school")
	if in, err := r.Install(dir); err != nil || in.Icon != "school" {
		t.Fatalf("symbol icon = %q, %v", in.Icon, err)
	}
}

func TestListedIcon(t *testing.T) {
	for icon, ok := range map[string]bool{
		"school":                                                  true,
		"data:image/png;base64,iVBORw0=":                          true,
		"data:image/svg+xml;base64,PHN2Zz4=":                      true,
		"https://example.org/icon.png":                            false,
		"data:text/html;base64,PGI+":                              false,
		"data:image/png;base64," + strings.Repeat("A", MaxIcon*2): false,
	} {
		if (listedIcon(icon) != "") != ok {
			t.Errorf("listedIcon(%.40q) kept = %v", icon, !ok)
		}
	}
}

func TestPluginPathContainment(t *testing.T) {
	r, _ := newRegistry(t)
	defer r.Stop()
	if err := r.Uninstall("../fake"); err == nil {
		t.Fatal("accepted traversal in plugin ID")
	}
	dir := pluginFolder(t, "bin/../bin/provider")
	if _, err := r.Preview(dir); err == nil {
		t.Fatal("accepted traversal in executable")
	}
	dir = pluginFolder(t, "bin/provider")
	if err := os.WriteFile(filepath.Join(dir, "logo.png"), []byte("png"), 0600); err != nil {
		t.Fatal(err)
	}
	withIcon(t, dir, "bin/../logo.png")
	if _, err := r.Preview(dir); err == nil {
		t.Fatal("accepted traversal in icon")
	}
	dir = pluginFolder(t, "bin/provider")
	outside := t.TempDir()
	if err := os.WriteFile(filepath.Join(outside, "logo.png"), []byte("private"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(outside, filepath.Join(dir, "images")); err != nil {
		t.Skip(err)
	}
	withIcon(t, dir, "images/logo.png")
	if _, err := r.Preview(dir); err == nil {
		t.Fatal("followed linked icon parent")
	}
	pkg := pluginFolder(t, "bin/provider")
	linked := t.TempDir()
	if err := os.Symlink(filepath.Join(pkg, "package.json"), filepath.Join(linked, "package.json")); err != nil {
		t.Fatal(err)
	}
	if _, err := ReadManifest(linked); err == nil {
		t.Fatal("accepted linked manifest")
	}
}
