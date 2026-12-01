package main

import (
	"go/importer"
	"os"
	"path/filepath"
	"testing"
)

func TestWireDeclarationsFollowSource(t *testing.T) {
	httpPkg, err := importer.Default().Import("net/http")
	if err != nil {
		t.Fatal(err)
	}
	file := filepath.Join(t.TempDir(), "routes.go")
	for _, field := range []string{"revision", "renamed_revision"} {
		source := "package sample\nimport web \"net/http\"\n" +
			"type Doc struct { Revision int64 `json:\"" + field + ",omitempty\"`; Internal int `json:\"-\"` }\n" +
			`func change(w web.ResponseWriter) {
				_ = apiError{409, "conflict"}
				writeJSON(w, web.StatusCreated, map[string]any{"document": Doc{}})
				bus.Publish("canvas_changed", nil)
				bus.Publish(event.Type, nil)
			}`
		if err := os.WriteFile(file, []byte(source), 0600); err != nil {
			t.Fatal(err)
		}
		var result inventory
		if err := result.scan(file, httpPkg); err != nil {
			t.Fatal(err)
		}
		if len(result.Fields) != 1 {
			t.Fatal(result.Fields)
		}
		got := result.Fields[0]
		if got.Name != field || got.Type != "int64" || got.Tag != field+",omitempty" || got.Owner != "Doc" || got.Line != 3 {
			t.Fatal(got)
		}
		if len(result.MapKeys) != 1 || result.MapKeys[0].Name != "document" {
			t.Fatal(result.MapKeys)
		}
		if len(result.Statuses) != 2 || result.Statuses[0].Code != 409 || result.Statuses[1].Code != 201 {
			t.Fatal(result.Statuses)
		}
		if len(result.Events) != 2 || result.Events[0].Name != "canvas_changed" || result.Events[1].Type != "expression" {
			t.Fatal(result.Events)
		}
	}
}
