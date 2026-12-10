package canvasfiles

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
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
		next, err := SaveDeskChange(root, base.Token, "draft-1", proposal)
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

func TestDeskDecisionKeepsUnrelatedSplitParts(t *testing.T) {
	root := openTestStore(t)
	var initial document
	if err := json.Unmarshal(loadSchemaFixture(t), &initial); err != nil {
		t.Fatal(err)
	}
	initial["objects"] = json.RawMessage(`[
		{"id":"slide","x":41.5,"y":-2,"text":"前😀后","future_card":true,"sources":[
			{"id":"source","kind":"pdf","location":{"page":3,"future_precise_region":{"unit":"normalized"}}}]},
		{"id":"recording","x":730,"y":2,"future_card":true}
	]`)
	initial["connections"] = json.RawMessage(`[{"id":"link","from":"slide","to":"recording","future_edge":true}]`)
	initial["plugin_objects"] = json.RawMessage(`[{"id":"widget","future_plugin":true}]`)
	initial["desk_decisions"] = json.RawMessage(`[{"id":"older","state":"accepted","future_receipt":true}]`)
	raw, _ := json.Marshal(initial)
	first, err := SaveCurrent(root, "", raw)
	if err != nil {
		t.Fatal(err)
	}
	movedKey := "cards/" + digest([]byte("slide"))
	bodyKey := "bodies/" + digest([]byte("slide"))
	base := first
	for i, step := range []struct {
		id, action, x string
	}{{"discarded-draft", "discarded", "41.5"}, {"draft", "accepted", "80"}, {"draft", "undone", "41.5"}} {
		// The library's typed document no longer includes any of the added fields.
		decisions := `[{"id":"older","state":"accepted"},{"id":"` + step.id + `","state":"` + step.action + `"}]`
		if step.id == "draft" {
			decisions = `[{"id":"discarded-draft","state":"discarded"},` + decisions[1:]
		}
		projected, _ := json.Marshal(document{
			"version": json.RawMessage(`9`), "revision": json.RawMessage(fmt.Sprint(5 + i)),
			"layers": initial["layers"], "strokes": json.RawMessage(`[]`),
			"objects":        json.RawMessage(`[{"id":"slide","x":` + step.x + `,"y":-2,"text":"前😀后"},{"id":"recording","x":730,"y":2}]`),
			"connections":    json.RawMessage(`[{"id":"link","from":"slide","to":"recording"}]`),
			"plugin_objects": json.RawMessage(`[{"id":"widget"}]`),
			"desk_decisions": json.RawMessage(decisions),
		})
		next, err := SaveDeskChange(root, base.Token, step.id, projected)
		if err != nil {
			t.Fatalf("%s: %v", step.action, err)
		}
		for key, hash := range base.parts {
			if key == "board/state" || key == "orders/decisions" || key == movedKey && step.action != "discarded" || key == "decisions/"+digest([]byte(step.id)) {
				continue
			}
			if next.parts[key] != hash {
				t.Fatalf("%s replaced %s", step.action, key)
			}
		}
		bodyHash := digest([]byte("前😀后"))
		card, err := root.ReadFile(Directory + "/" + blobPath(movedKey, next.parts[movedKey]))
		if err != nil || !bytes.Contains(card, []byte(`"future_precise_region"`)) || !bytes.Contains(card, []byte(bodyHash)) || !bytes.Contains(card, []byte(`"x":`+step.x)) {
			t.Fatalf("%s card %s: %v", step.action, card, err)
		}
		body, err := root.ReadFile(Directory + "/" + blobPath(bodyKey, bodyHash))
		if err != nil || string(body) != "前😀后" || !bytes.Contains(next.Document, []byte(`"future_board"`)) || !bytes.Contains(next.Document, []byte(`"future_receipt"`)) {
			t.Fatalf("%s lost board data or Markdown body: %v", step.action, err)
		}
		base = next
	}
}
