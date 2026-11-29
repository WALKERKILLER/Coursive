package canvasfiles

import (
	"bytes"
	"encoding/json"
	"errors"
	"io/fs"
	"os"
	"strings"
	"testing"
)

func loadSchemaFixture(t *testing.T) []byte {
	t.Helper()
	raw, err := os.ReadFile("../../../docs/specs/fixtures/canvas-schema.json")
	if err != nil {
		t.Fatal(err)
	}
	return bytes.TrimSpace(raw)
}

func TestPortableSplitSchema(t *testing.T) {
	data := loadSchemaFixture(t)
	root := openTestStore(t)
	view, err := SaveCurrent(root, "", data)
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(view.Document), "camera") || strings.Contains(string(view.Document), "drag_preview") {
		t.Fatalf("transient field in projection: %s", view.Document)
	}
	if !bytes.Contains(view.Document, []byte(`"future_field":"optional"`)) || !bytes.Contains(view.Document, []byte(`"time_end_ms":2100`)) {
		t.Fatalf("lost an additive field or video address: %s", view.Document)
	}
	var count int
	err = fs.WalkDir(root.FS(), Directory, func(name string, entry fs.DirEntry, err error) error {
		if err != nil || entry.IsDir() || !strings.HasSuffix(name, ".json") {
			return err
		}
		data, err := root.ReadFile(name)
		if err != nil {
			return err
		}
		count++
		for _, needle := range []string{`"camera"`, `"hover"`, `"selection"`, `"render_cache"`, "/Users/", ".study-cache/"} {
			if bytes.Contains(data, []byte(needle)) {
				t.Fatalf("leaked %s into %s", needle, name)
			}
		}
		if !bytes.Contains(data, []byte(`"schemaVersion":1`)) {
			t.Fatalf("unversioned record: %s", name)
		}
		if strings.Contains(name, "/cards/") && bytes.Contains(data, []byte(`"id":"slide"`)) &&
			!bytes.Contains(data, []byte(`"region":{"x":0.2,"y":0.1,"width":0.5,"height":0.3}`)) {
			t.Fatalf("region not stored as normalized coordinates: %s", data)
		}
		return nil
	})
	if err != nil || count < 5 {
		t.Fatal(count, err)
	}
	for _, path := range []string{"/Users/teacher/PDF.pdf", "D:\\lesson\\slides.pdf", "a/../slides.pdf", "//host/source.pdf"} {
		bad := bytes.ReplaceAll(data, []byte("notebooks/fixture/study-assets/slides/source.pdf"), []byte(strings.ReplaceAll(path, "\\", "\\\\")))
		if _, err = SaveCurrent(root, view.Token, bad); !errors.Is(err, ErrInvalid) {
			t.Fatalf("accepted %s: %v", path, err)
		}
	}
}

func TestDeskChangesRetainVerbatimInk(t *testing.T) {
	root := openTestStore(t)
	data := loadSchemaFixture(t)
	initial, err := SaveCurrent(root, "", data)
	if err != nil {
		t.Fatal(err)
	}
	key := "ink/" + digest([]byte("pen-1"))
	ink := initial.parts[key]
	raw, err := root.ReadFile(Directory + "/" + blobPath(key, ink))
	if err != nil {
		t.Fatal(err)
	}

	// The desk API can project known fields and still must preserve
	// future data in an existing ink blob exactly.
	var editor document
	if err = json.Unmarshal(initial.Document, &editor); err != nil {
		t.Fatal(err)
	}
	editor["strokes"] = json.RawMessage(`[]`)
	base := initial
	for _, state := range []string{"accepted", "undone"} {
		editor["desk_decisions"] = json.RawMessage(`[{"id":"draft-1","state":"` + state + `"}]`)
		proposal, _ := json.Marshal(editor)
		next, err := SaveDeskChange(root, base.Token, proposal)
		if err != nil || next.parts[key] != ink || !bytes.Contains(next.Document, []byte(`"future_tilt"`)) {
			t.Fatalf("%s rewrote the ink: %v", state, err)
		}
		after, err := root.ReadFile(Directory + "/" + blobPath(key, ink))
		if err != nil || !bytes.Equal(after, raw) {
			t.Fatal("ink bytes changed", err)
		}
		base = next
	}
}
