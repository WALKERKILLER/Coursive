// Print source declarations and construction sites used to inspect daemon contracts.
// Run from the repository root. No daemon, credentials or library are required.
package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"go/ast"
	"go/constant"
	"go/format"
	"go/importer"
	"go/parser"
	"go/token"
	"go/types"
	"io/fs"
	"os"
	"path/filepath"
	"reflect"
	"strconv"
	"strings"
)

type site struct {
	File  string `json:"file"`
	Line  int    `json:"line"`
	Owner string `json:"owner"`
	Name  string `json:"name"`
	Type  string `json:"type,omitempty"`
	Tag   string `json:"jsonTag,omitempty"`
	Code  int64  `json:"code,omitempty"`
}

type inventory struct {
	Fields     []site `json:"structFields"`
	MapKeys    []site `json:"mapKeys"`
	Statuses   []site `json:"httpStatuses"`
	Events     []site `json:"eventPublications"`
	Proxies    []site `json:"httpProxies"`
	CustomJSON []site `json:"customJSONMethods"`
}

func expression(fset *token.FileSet, n ast.Node) string {
	var b bytes.Buffer
	if err := format.Node(&b, fset, n); err != nil {
		panic(err)
	}
	return b.String()
}

func stringLiteral(e ast.Expr) (string, bool) {
	lit, ok := e.(*ast.BasicLit)
	if !ok || lit.Kind != token.STRING {
		return "", false
	}
	s, err := strconv.Unquote(lit.Value)
	return s, err == nil
}

type scanner struct {
	*inventory
	file       string
	owner      string
	tokens     *token.FileSet
	httpName   string
	eventsName string
	httpPkg    *types.Package
}

func (s *scanner) site(n ast.Node, name string) site {
	return site{File: filepath.ToSlash(s.file), Line: s.tokens.Position(n.Pos()).Line, Owner: s.owner, Name: name}
}

func (s *scanner) fields(st *ast.StructType) {
	for _, field := range st.Fields.List {
		tag := ""
		if field.Tag != nil {
			raw, err := strconv.Unquote(field.Tag.Value)
			if err != nil {
				panic(err)
			}
			tag = reflect.StructTag(raw).Get("json")
		}
		if tag == "-" {
			continue
		}
		fieldType := expression(s.tokens, field.Type)
		if _, inline := field.Type.(*ast.StructType); inline {
			fieldType = "struct"
		}
		jsonName, _, _ := strings.Cut(tag, ",")
		record := func(name string) {
			if jsonName != "" {
				name = jsonName
			}
			item := s.site(field, name)
			item.Tag, item.Type = tag, fieldType
			s.Fields = append(s.Fields, item)
		}
		if len(field.Names) == 0 {
			record("(embedded)")
		}
		for _, id := range field.Names {
			if id.IsExported() {
				record(id.Name)
			}
		}
	}
}

// Symbolic status references are collected by the selector visitor. At response
// sites also record numeric literals and expressions whose values depend on I/O.
func (s *scanner) status(e ast.Expr) {
	if sel, ok := e.(*ast.SelectorExpr); ok && s.httpStatus(sel) != nil {
		return
	}
	item := s.site(e, expression(s.tokens, e))
	if lit, ok := e.(*ast.BasicLit); ok && lit.Kind == token.INT {
		item.Code, _ = strconv.ParseInt(lit.Value, 0, 64)
	}
	s.Statuses = append(s.Statuses, item)
}

func (s *scanner) httpStatus(v *ast.SelectorExpr) *types.Const {
	id, ok := v.X.(*ast.Ident)
	if !ok || id.Name != s.httpName || !strings.HasPrefix(v.Sel.Name, "Status") {
		return nil
	}
	c, _ := s.httpPkg.Scope().Lookup(v.Sel.Name).(*types.Const)
	return c
}

func (s *scanner) literal(v *ast.CompositeLit) {
	if sel, ok := v.Type.(*ast.SelectorExpr); ok && sel.Sel.Name == "Event" {
		if pkg, ok := sel.X.(*ast.Ident); ok && pkg.Name == s.eventsName {
			for _, elt := range v.Elts {
				if kv, ok := elt.(*ast.KeyValueExpr); ok && expression(s.tokens, kv.Key) == "Type" {
					s.event(kv.Value)
				}
			}
		}
	}
	if id, ok := v.Type.(*ast.Ident); ok && id.Name == "apiError" && len(v.Elts) > 0 {
		if _, keyed := v.Elts[0].(*ast.KeyValueExpr); !keyed {
			s.status(v.Elts[0])
			return
		}
		for _, elt := range v.Elts {
			if kv, ok := elt.(*ast.KeyValueExpr); ok && expression(s.tokens, kv.Key) == "Code" {
				s.status(kv.Value)
			}
		}
	}
	if _, ok := v.Type.(*ast.MapType); !ok {
		return
	}
	for _, elt := range v.Elts {
		if kv, ok := elt.(*ast.KeyValueExpr); ok {
			if key, ok := stringLiteral(kv.Key); ok {
				s.MapKeys = append(s.MapKeys, s.site(kv, key))
			}
		}
	}
}

func (s *scanner) call(v *ast.CallExpr) {
	if id, ok := v.Fun.(*ast.Ident); ok && id.Name == "writeJSON" && len(v.Args) >= 2 {
		s.status(v.Args[1])
		return
	}
	sel, ok := v.Fun.(*ast.SelectorExpr)
	if !ok {
		return
	}
	switch sel.Sel.Name {
	case "WriteHeader":
		if len(v.Args) == 1 {
			s.status(v.Args[0])
		}
	case "Error":
		if id, ok := sel.X.(*ast.Ident); ok && id.Name == s.httpName && len(v.Args) == 3 {
			s.status(v.Args[2])
		}
	case "Publish", "publish":
		if len(v.Args) < 2 {
			return
		}
		s.event(v.Args[0])
	case "Handle":
		if id, ok := sel.X.(*ast.Ident); ok && id.Name == "mux" && len(v.Args) == 2 {
			if path, ok := stringLiteral(v.Args[0]); ok {
				item := s.site(v, path)
				item.Type = expression(s.tokens, v.Args[1])
				s.Proxies = append(s.Proxies, item)
			}
		}
	}
}

func (s *scanner) event(e ast.Expr) {
	name, literal := stringLiteral(e)
	if !literal {
		name = expression(s.tokens, e)
	}
	item := s.site(e, name)
	item.Type = "literal"
	if !literal {
		item.Type = "expression"
	}
	s.Events = append(s.Events, item)
}

func (s *scanner) inspect(n ast.Node) {
	ast.Inspect(n, func(node ast.Node) bool {
		switch v := node.(type) {
		case *ast.StructType:
			s.fields(v)
		case *ast.CompositeLit:
			s.literal(v)
		case *ast.SelectorExpr:
			if c := s.httpStatus(v); c != nil {
				item := s.site(v, v.Sel.Name)
				item.Code, _ = constant.Int64Val(c.Val())
				s.Statuses = append(s.Statuses, item)
			}
		case *ast.CallExpr:
			s.call(v)
		}
		return true
	})
}

func (inv *inventory) scan(path string, httpPkg *types.Package) error {
	s := scanner{inventory: inv, file: path, tokens: token.NewFileSet(), httpPkg: httpPkg}
	f, err := parser.ParseFile(s.tokens, path, nil, parser.SkipObjectResolution)
	if err != nil {
		return err
	}
	for _, imp := range f.Imports {
		if strings.Trim(imp.Path.Value, "\"") == "github.com/walkerkiller/coursive/daemon/internal/events" {
			s.eventsName = "events"
			if imp.Name != nil {
				s.eventsName = imp.Name.Name
			}
		}
		if imp.Path.Value == `"net/http"` {
			s.httpName = "http"
			if imp.Name != nil {
				s.httpName = imp.Name.Name
			}
		}
	}
	for _, decl := range f.Decls {
		switch d := decl.(type) {
		case *ast.FuncDecl:
			s.owner = d.Name.Name
			if d.Recv != nil {
				s.owner = expression(s.tokens, d.Recv.List[0].Type) + "." + s.owner
				if d.Name.Name == "MarshalJSON" || d.Name.Name == "UnmarshalJSON" {
					inv.CustomJSON = append(inv.CustomJSON, s.site(d, d.Name.Name))
				}
			}
			s.inspect(d)
		case *ast.GenDecl:
			for _, spec := range d.Specs {
				switch b := spec.(type) {
				case *ast.TypeSpec:
					s.owner = b.Name.Name
				case *ast.ValueSpec:
					s.owner = b.Names[0].Name
				default:
					continue
				}
				s.inspect(spec)
			}
		}
	}
	return nil
}

func collect() error {
	httpPkg, err := importer.Default().Import("net/http")
	if err != nil {
		return err
	}
	var inv inventory
	for _, root := range []string{"daemon/cmd/coursive-daemon", "daemon/internal"} {
		err = filepath.WalkDir(root, func(path string, entry fs.DirEntry, err error) error {
			if err != nil {
				return err
			}
			if entry.IsDir() && entry.Name() == "testdata" {
				return filepath.SkipDir
			}
			if entry.IsDir() || !strings.HasSuffix(path, ".go") || strings.HasSuffix(path, "_test.go") {
				return nil
			}
			return inv.scan(path, httpPkg)
		})
		if err != nil {
			return err
		}
	}
	return json.NewEncoder(os.Stdout).Encode(inv)
}

func main() {
	if err := collect(); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}
