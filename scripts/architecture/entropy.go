// Parse every build variant without loading modules or selecting a GOOS.
package main

import (
	"encoding/json"
	"go/ast"
	"go/parser"
	"go/token"
	"io/fs"
	"log"
	"os"
	"path"
	"path/filepath"
	"strconv"
	"strings"
)

type candidate struct {
	File        string `json:"file"`
	Line        int    `json:"line"`
	Package     string `json:"package"`
	Name        string `json:"name"`
	RefsInProd  int    `json:"refsInProd"`
	RefsInTests int    `json:"refsInTests"`
}

type symbol struct{ dir, name string }

func weakMap(m *ast.MapType) bool {
	key, ok := ast.Unparen(m.Key).(*ast.Ident)
	if !ok || key.Name != "string" {
		return false
	}
	switch value := ast.Unparen(m.Value).(type) {
	case *ast.Ident:
		return value.Name == "any"
	case *ast.InterfaceType:
		return len(value.Methods.List) == 0
	}
	return false
}

func main() {
	files := token.NewFileSet()
	prod, tests := map[symbol]int{}, map[symbol]int{}
	var declarations []candidate
	weak := 0
	err := filepath.WalkDir("daemon", func(filename string, entry fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if entry.IsDir() {
			switch entry.Name() {
			case "vendor", "testdata", "testfixture":
				return filepath.SkipDir
			}
			return nil
		}
		if !strings.HasSuffix(filename, ".go") {
			return nil
		}
		file, err := parser.ParseFile(files, filename, nil, parser.SkipObjectResolution)
		if err != nil {
			return err
		}
		filename = filepath.ToSlash(filename)
		dir := path.Dir(filename)
		internal := strings.HasPrefix(filename, "daemon/internal/")
		test := strings.HasSuffix(filename, "_test.go")
		refs := prod
		if test {
			refs = tests
		}

		// A selector refers to a package function only through a package import.
		imports := map[string]string{}
		for _, spec := range file.Imports {
			uri, _ := strconv.Unquote(spec.Path.Value)
			_, suffix, ok := strings.Cut(uri, "/internal/")
			if !ok {
				continue
			}
			alias := path.Base(uri)
			if spec.Name != nil {
				alias = spec.Name.Name
			}
			imports[alias] = "daemon/internal/" + suffix
		}
		nonlocal := make(map[*ast.Ident]bool)
		ast.Inspect(file, func(node ast.Node) bool {
			switch n := node.(type) {
			case *ast.FuncDecl:
				// Receiver methods (including implicit interface implementations)
				// are outside the package-level function inventory.
				if internal && !test && n.Recv == nil && n.Name.Name != "main" && n.Name.Name != "init" {
					pos := files.PositionFor(n.Name.Pos(), false)
					declarations = append(declarations, candidate{
						File: filename, Line: pos.Line, Package: file.Name.Name, Name: n.Name.Name,
					})
				}
				nonlocal[n.Name] = true
			case *ast.SelectorExpr:
				if x, ok := n.X.(*ast.Ident); ok && imports[x.Name] != "" {
					refs[symbol{imports[x.Name], n.Sel.Name}]++
				}
				nonlocal[n.Sel] = true
			case *ast.Ident:
				if nonlocal[n] {
					break
				}
				refs[symbol{dir, n.Name}]++
				if target := imports["."]; target != "" && n.IsExported() {
					refs[symbol{target, n.Name}]++
				}
			case *ast.MapType:
				if internal && !test && weakMap(n) {
					weak++
				}
			}
			return true
		})
		return nil
	})
	if err != nil {
		log.Fatal(err)
	}

	dead := []candidate{}
	for _, fn := range declarations {
		key := symbol{path.Dir(fn.File), fn.Name}
		if prod[key] == 0 {
			fn.RefsInTests = tests[key]
			dead = append(dead, fn)
		}
	}
	if err := json.NewEncoder(os.Stdout).Encode(map[string]any{"candidates": dead, "weakMaps": weak}); err != nil {
		log.Fatal(err)
	}
}
