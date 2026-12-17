// Parse every production file including platform-specific variants.
package main

import (
	"fmt"
	"go/parser"
	"go/token"
	"io/fs"
	"log"
	"path"
	"path/filepath"
	"strconv"
	"strings"
)

const prefix = "github.com/walkerkiller/coursive/daemon/"

func main() {
	graph := map[string][]string{}
	files := token.NewFileSet()
	err := filepath.WalkDir("daemon", func(name string, d fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if d.IsDir() && (d.Name() == "testdata" || d.Name() == "testfixture" || d.Name() == "vendor") {
			return filepath.SkipDir
		}
		if !strings.HasSuffix(name, ".go") || strings.HasSuffix(name, "_test.go") {
			return nil
		}
		f, err := parser.ParseFile(files, name, nil, parser.ImportsOnly)
		if err != nil {
			return err
		}
		owner := strings.TrimPrefix(path.Dir(filepath.ToSlash(name)), "daemon/")
		for _, imp := range f.Imports {
			value, err := strconv.Unquote(imp.Path.Value)
			if err != nil {
				return err
			}
			dep, ok := strings.CutPrefix(value, prefix)
			if !ok {
				continue
			}
			if strings.HasPrefix(dep+"/", "internal/upgrade/") && !strings.HasPrefix(owner+"/", "internal/upgrade/") && owner != "internal/bootstrap" && owner != "internal/upgradecontroller" {
				return fmt.Errorf("%s: upgrade import outside controller", files.Position(imp.Pos()))
			}
			if strings.HasPrefix(dep+"/", "internal/testfixture/") {
				return fmt.Errorf("%s: test fixture imported by runtime", name)
			}
			graph[owner] = append(graph[owner], dep)
		}
		return nil
	})
	if err != nil {
		log.Fatal(err)
	}
	seen := map[string]bool{}
	var visit func(string, []string)
	visit = func(n string, stack []string) {
		if done, ok := seen[n]; ok {
			if !done {
				log.Fatalf("import cycle: %s", strings.Join(append(stack, n), " -> "))
			}
			return
		}
		seen[n] = false
		for _, dep := range graph[n] {
			visit(dep, append(stack, n))
		}
		seen[n] = true
	}
	for n := range graph {
		visit(n, nil)
	}
	fmt.Printf("Checked %d Go packages.\n", len(seen))
}
