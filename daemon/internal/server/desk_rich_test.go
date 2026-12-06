package server

import (
	"crypto/sha256"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/pdftest"
)

func boundDraft(f *appFixture, scope string, ops []map[string]any, want int) map[string]any {
	f.t.Helper()
	m := f.call("POST", "/desk/tool/canvas_map", scope, map[string]any{}, 200).(map[string]any)
	return f.call("POST", "/desk/tool/propose", scope, map[string]any{"base": m["base"], "title": "Review", "operations": ops}, want).(map[string]any)
}
func TestScopedMaterialImportAndSourcedDraft(t *testing.T) {
	pdftest.RequirePagedRenderer(t)
	f := newAppFixture(t)
	key := f.grant()["key"].(string)
	canvas, scope := f.createBound(key)
	dir, e := filepath.EvalSymlinks(t.TempDir())
	if e != nil {
		t.Fatal(e)
	}
	name := filepath.Join(dir, "notes.md")
	if e = os.WriteFile(name, []byte("# Origin\n\nEvidence"), 0600); e != nil {
		t.Fatal(e)
	}
	pdf := filepath.Join(dir, "paper.pdf")
	pdftest.WriteTwoPagePDF(t, pdf)
	input := map[string]any{"request_id": "batch-1", "canvas_id": canvas, "paths": []string{name, pdf}}
	f.tool(key, "import_materials", input, 403)
	a := f.tool(scope, "import_materials", input, 200).(map[string]any)
	if f.tool(scope, "import_materials", input, 200).(map[string]any)["request_id"] != a["request_id"] {
		t.Fatal("duplicate")
	}
	if v := f.tool(scope, "list_folder", map[string]any{}, 200).(map[string]any); len(v["items"].([]any)) != 0 {
		t.Fatal("pre-approval side effect")
	}
	id := a["request_id"].(string)
	f.decide(id, "accept")
	f.decide(id, "accept")
	list := f.tool(scope, "list_folder", map[string]string{"query": "notes"}, 200).(map[string]any)
	if len(list["items"].([]any)) != 1 {
		t.Fatal(list)
	}
	part := f.tool(scope, "read_material_passage", map[string]any{"path": "notes.md", "offset": 10, "limit": 8}, 200).(map[string]any)
	token := part["source_token"].(string)
	op := map[string]any{"op": "add", "id": "handout", "layer": "main", "title": "Handout", "text": "# Lesson\n**Idea**", "x": 0, "y": 0, "sources": []string{"never-read"}}
	boundDraft(f, scope, []map[string]any{op}, 403)
	op["sources"] = []string{token}
	other := f.grant()["binding"].(map[string]any)["key"].(string)
	boundDraft(f, other, []map[string]any{op}, 403)
	proofKey := sha256.Sum256([]byte(token))
	lease := f.server.bridge.proofs.items[proofKey]
	old := lease
	lease.Until = time.Now().Add(-time.Minute)
	f.server.bridge.proofs.items[proofKey] = lease
	boundDraft(f, scope, []map[string]any{op}, 403)
	f.server.bridge.proofs.items[proofKey] = old
	ops := []map[string]any{op, {"op": "add_material_card", "id": "paper", "layer": "main", "path": "paper.pdf", "x": 600, "y": 0}, {"op": "add_lecture_card", "id": "lesson", "layer": "main", "lecture_id": "math-1", "x": 1200, "y": 0}}
	staged := boundDraft(f, scope, ops, 200)
	task := staged["task"].(string)
	base := "/api/desk/notebook/" + strings.TrimPrefix(canvas, "nb:") + "/drafts/" + task
	f.call("POST", base+"/accepted", scope, nil, 401)
	meta := f.call("GET", base+"/material/paper", f.server.Token, nil, 200).(map[string]any)
	if meta["png"] == nil {
		t.Fatal("no native PDF preview")
	}
	f.call("POST", base+"/accepted", f.server.Token, nil, 200)
	doc, e := f.server.documentFor(t.Context(), canvas)
	if e != nil || len(doc.Objects) != 3 || doc.Objects[0].Format != "markdown" || len(doc.Objects[0].Sources) != 1 || doc.Objects[1].Type != "pdfdoc" || doc.Objects[2].Generation != "desk-lecture" {
		t.Fatalf("materialization: %v %v", doc.Objects, e)
	}
	aID := doc.Objects[0].Sources[0].ID
	f.server.bridge.proofs.items = nil
	result := f.call("GET", base+"/sources/"+aID, f.server.Token, nil, 200).(map[string]any)
	if result["text"] != "Evidence" {
		t.Fatal(result)
	}
	f.call("POST", base+"/undone", f.server.Token, nil, 200)
	d, e := f.server.documentFor(t.Context(), canvas)
	if e != nil || len(d.Objects) != 0 {
		t.Fatalf("undo %v: %+v", e, d.Objects)
	}
	f.decide(id, "undo")
	if b, e := os.ReadFile(name); e != nil || !strings.Contains(string(b), "Evidence") {
		t.Fatal("source lost", e)
	}
}
func TestDeskAcceptanceRechecksOriginalAndWholeBatch(t *testing.T) {
	f := newAppFixture(t)
	canvas, scope := f.createBound(f.grant()["key"].(string))
	ctx := t.Context()
	if _, e := f.server.Lib.UploadFolderMaterial(ctx, canvas, "read.md", strings.NewReader("evidence")); e != nil {
		t.Fatal(e)
	}
	part := f.tool(scope, "read_material_passage", map[string]string{"path": "read.md"}, 200).(map[string]any)
	op := map[string]any{"op": "add", "id": "note", "layer": "main", "title": "Note", "text": "body", "x": 0, "y": 0, "sources": []string{part["source_token"].(string)}}
	r := boundDraft(f, scope, []map[string]any{op}, 200)
	file, e := f.server.Lib.OpenFolderMaterial(ctx, canvas, "read.md")
	if e != nil {
		t.Fatal(e)
	}
	name := file.Name()
	file.Close()
	if e = os.WriteFile(name, []byte("changed"), 0600); e != nil {
		t.Fatal(e)
	}
	boundDraft(f, scope, []map[string]any{op}, 412)
	f.call("POST", "/api/desk/notebook/"+strings.TrimPrefix(canvas, "nb:")+"/drafts/"+r["task"].(string)+"/accepted", f.server.Token, nil, 412)
	d, e := f.server.documentFor(ctx, canvas)
	if e != nil || len(d.Objects) != 0 {
		b, _ := json.Marshal(d.Objects)
		t.Fatal(string(b), e)
	}
}
