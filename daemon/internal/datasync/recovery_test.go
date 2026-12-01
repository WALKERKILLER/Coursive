package datasync

import (
	"bytes"
	"context"
	"errors"
	"os"
	"path/filepath"
	"testing"
	"testing/synctest"
	"time"
)

func TestSuccessiveRestoresKeepEachLocalRevision(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		source, target := newDevice(t), newDevice(t)
		const note = "library/notes/shared.md"
		source.write(t, note, "archived", time.Hour)
		var archive bytes.Buffer
		ctx := context.Background()
		if err := source.Export(ctx, &archive, false); err != nil {
			t.Fatal(err)
		}
		copies := make(map[string]string)
		for _, edit := range []string{"first local edit", "second local edit"} {
			target.write(t, note, edit, 0)
			preview, err := target.Receive(ctx, bytes.NewReader(archive.Bytes()))
			if err != nil {
				t.Fatal(err)
			}
			result, err := target.Restore(ctx, preview.ID, "overwrite")
			if err != nil || result.Written != 1 || result.Conflict == "" {
				t.Fatalf("restore = %+v, %v", result, err)
			}
			copies[edit] = filepath.Join(result.Conflict, "notes", "shared.md")
		}
		for edit, path := range copies {
			if got, err := os.ReadFile(path); err != nil || string(got) != edit {
				t.Errorf("recovery copy for %q = %q, %v", edit, got, err)
			}
		}
	})
}

func TestCopyAsideReportsMissingSource(t *testing.T) {
	dir := t.TempDir()
	if err := copyAside(filepath.Join(dir, "missing"), filepath.Join(dir, "kept")); !errors.Is(err, os.ErrNotExist) {
		t.Fatalf("copy of missing source returned %v", err)
	}
}

func TestThreeDeviceCanvasSyncRetainsAllEdits(t *testing.T) {
	srv := davServer(t)
	devices := []*device{newDevice(t), newDevice(t), newDevice(t)}
	const canvas = "library/notebooks/shared/study-canvas.json"
	const rel = "notebooks/shared"
	const macEdit = `{"version":1,"revision":4,"strokes":[{"id":"mac"}]}`
	edits := []string{macEdit, `{"version":1,"revision":2,"strokes":[{"id":"windows"}]}`, `{"version":1,"revision":3,"strokes":[{"id":"android"}]}`}
	names := []string{"mac", "windows", "android"}
	devices[0].write(t, canvas, `{"version":1,"revision":1,"strokes":[]}`, time.Hour)
	for i, d := range devices {
		connect(t, d, srv.URL, false)
		d.sync(t)
		d.write(t, "library/notes/"+names[i]+".md", names[i], time.Hour)
		if err := os.WriteFile(filepath.Join(d.Roots.Library, rel, "viewport.local.json"), []byte(names[i]), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	for i, d := range devices {
		d.write(t, canvas, edits[i], time.Duration(i)*time.Minute)
	}
	devices[0].sync(t)
	for i, d := range devices[1:] {
		res := d.sync(t)
		if len(res.Errors) != 0 || res.Conflicts != 1 || res.ConflictDir == "" {
			t.Fatalf("%s conflict = %+v", names[i+1], res)
		}
		if got, err := os.ReadFile(filepath.Join(res.ConflictDir, rel, "study-canvas.json")); err != nil || string(got) != edits[i+1] {
			t.Fatalf("%s losing edit = %q, %v", names[i+1], got, err)
		}
	}
	for i, d := range devices {
		d.sync(t)
		if got := d.read(canvas); got != macEdit {
			t.Fatalf("%s canvas = %q", names[i], got)
		}
		for _, name := range names {
			if got := d.read("library/notes/" + name + ".md"); got != name {
				t.Errorf("%s lost note %s", names[i], name)
			}
		}
		if got, err := os.ReadFile(filepath.Join(d.Roots.Library, rel, "viewport.local.json")); err != nil || string(got) != names[i] {
			t.Errorf("%s viewport = %q, %v", names[i], got, err)
		}
		if r := d.sync(t); len(r.Errors) != 0 || r.Uploaded+r.Downloaded+r.Deleted+r.Conflicts != 0 {
			t.Errorf("%s did not converge: %+v", names[i], r)
		}
	}
}
