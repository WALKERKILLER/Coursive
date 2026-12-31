package server

import (
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"reflect"
	"slices"
	"strings"
	"testing"

	"github.com/walkerkiller/coursive/daemon/internal/canvas"
	"github.com/walkerkiller/coursive/daemon/internal/courses"
	"github.com/walkerkiller/coursive/daemon/internal/datasync"
	"github.com/walkerkiller/coursive/daemon/internal/devicelink"
)

var updateContracts = flag.Bool("update-contracts", false, "write the types of the app and the assistant")

// clientTypes are the bodies whose Dart and Node types come from Go. app says
// whether the app sends or receives one; agent marks those the assistant uses.
var clientTypes = []struct {
	of    reflect.Type
	app   string
	agent bool
}{
	{of: reflect.TypeFor[uiView](), app: "sends"},
	{of: reflect.TypeFor[uiLease](), app: "receives"},
	{of: reflect.TypeFor[uiCommandEvent](), app: "receives"},
	{of: reflect.TypeFor[uiCommandReport](), app: "sends"},
	{of: reflect.TypeFor[uiSnapshot](), agent: true},
	{of: reflect.TypeFor[uiCommandRequest](), agent: true},
	{of: reflect.TypeFor[uiOutcome](), agent: true},
	{of: reflect.TypeFor[courses.LocalMaterials](), agent: true},
	{of: reflect.TypeFor[canvas.DeletedCards](), app: "receives"},
	{of: reflect.TypeFor[canvas.RestoreCard](), app: "sends"},
	{of: reflect.TypeFor[canvas.RestoredCard](), app: "receives"},
	{of: reflect.TypeFor[devicelink.Devices](), app: "receives"},
	{of: reflect.TypeFor[devicelink.Invitation](), app: "receives"},
	{of: reflect.TypeFor[placesElsewhere](), app: "receives"},
	{of: reflect.TypeFor[pendingCards](), app: "receives"},
	{of: reflect.TypeFor[workList](), app: "receives"},
	{of: reflect.TypeFor[cardAnswer](), app: "sends"},
	{of: reflect.TypeFor[cardOutcome](), app: "receives"},
	{of: reflect.TypeFor[inviteDevice](), app: "sends"},
	{of: reflect.TypeFor[joinDevice](), app: "sends"},
	{of: reflect.TypeFor[answerDevice](), app: "sends"},
	{of: reflect.TypeFor[useRelay](), app: "sends"},
	{of: reflect.TypeFor[datasync.Unsent](), app: "receives"},
	{of: reflect.TypeFor[datasync.SharedToken](), app: "receives"},
}

const contractHeader = "// Generated from the daemon's Go types by contracts_test.go. Do not edit.\n" +
	"// cd daemon && go test ./internal/server -run TestClientContracts -update-contracts\n"

func TestClientContracts(t *testing.T) {
	var dart, node []reflect.Type
	sent, received := map[reflect.Type]bool{}, map[reflect.Type]bool{}
	for _, c := range clientTypes {
		for _, one := range contractStructs(c.of) {
			if c.agent && !slices.Contains(node, one) {
				node = append(node, one)
			}
			if c.app != "" && !slices.Contains(dart, one) {
				dart = append(dart, one)
			}
			sent[one] = sent[one] || c.app == "sends"
			received[one] = received[one] || c.app == "receives"
		}
	}
	var app, agent strings.Builder
	app.WriteString(contractHeader + "// dart format off\n")
	for _, one := range dart {
		app.WriteString("\n" + dartClass(one, sent[one], received[one]))
	}
	agent.WriteString(contractHeader)
	for _, one := range node {
		agent.WriteString("\n" + nodeInterface(one))
	}
	for name, want := range map[string]string{
		"../../../app/lib/core/contracts.g.dart": app.String(),
		"../../../agent/src/contracts.gen.d.ts":  agent.String(),
	} {
		if *updateContracts {
			if err := os.WriteFile(name, []byte(want), 0o644); err != nil {
				t.Fatal(err)
			}
			continue
		}
		got, err := os.ReadFile(name)
		if err != nil {
			t.Fatal(err)
		}
		if strings.ReplaceAll(string(got), "\r\n", "\n") != want {
			t.Errorf("%s differs from the Go types; run the command in its header", name)
		}
	}
}

type contractField struct {
	key      string
	of       reflect.Type
	optional bool
}

// contractFields lists the JSON fields of a struct, embedded ones in place.
func contractFields(of reflect.Type) []contractField {
	var out []contractField
	for i := range of.NumField() {
		f := of.Field(i)
		tag, tagged := f.Tag.Lookup("json")
		if f.Anonymous && !tagged {
			out = append(out, contractFields(f.Type)...)
			continue
		}
		key, options, _ := strings.Cut(tag, ",")
		if !tagged || key == "-" {
			if f.IsExported() && key != "-" {
				panic(of.String() + "." + f.Name + " has no JSON name")
			}
			continue
		}
		out = append(out, contractField{key, f.Type, strings.Contains(options, "omitempty")})
	}
	return out
}

// contractStructs returns a struct after the structs its fields use.
func contractStructs(of reflect.Type) []reflect.Type {
	var out []reflect.Type
	for _, f := range contractFields(of) {
		inner := f.of
		for inner.Kind() == reflect.Pointer || inner.Kind() == reflect.Slice || inner.Kind() == reflect.Map {
			inner = inner.Elem()
		}
		if inner.Kind() == reflect.Struct {
			out = append(out, contractStructs(inner)...)
		}
	}
	return append(out, of)
}

func contractName(of reflect.Type) string {
	return strings.ToUpper(of.Name()[:1]) + of.Name()[1:]
}

var rawJSON = reflect.TypeFor[json.RawMessage]()

func dartType(of reflect.Type) string {
	if of == rawJSON {
		return "Object?"
	}
	switch of.Kind() {
	case reflect.String:
		return "String"
	case reflect.Bool:
		return "bool"
	case reflect.Int, reflect.Int64:
		return "int"
	case reflect.Float64:
		return "double"
	case reflect.Pointer:
		return dartType(of.Elem())
	case reflect.Slice:
		return "List<" + dartType(of.Elem()) + ">"
	case reflect.Map:
		return "Map<String, " + dartType(of.Elem()) + ">"
	case reflect.Struct:
		return contractName(of)
	}
	panic("no Dart type for " + of.String())
}

// dartRead decodes v, which is dynamic, as a value of the type.
func dartRead(of reflect.Type, v string) string {
	if of == rawJSON {
		return v
	}
	switch of.Kind() {
	case reflect.Float64:
		return "(" + v + " as num).toDouble()"
	case reflect.Pointer:
		return dartRead(of.Elem(), v)
	case reflect.Slice:
		return "[for (final e in " + v + " as List) " + dartRead(of.Elem(), "e") + "]"
	case reflect.Map:
		return "{for (final e in (" + v + " as Map).entries) e.key as String: " + dartRead(of.Elem(), "e.value") + "}"
	case reflect.Struct:
		return contractName(of) + ".fromJson(" + v + " as Map)"
	}
	return v + " as " + dartType(of)
}

func dartWrite(of reflect.Type, v string, optional bool) string {
	inner, call := of, ".toJson()"
	if inner.Kind() == reflect.Pointer {
		inner = inner.Elem()
	}
	if optional {
		call = "?.toJson()"
	}
	if inner.Kind() == reflect.Struct {
		return v + call
	}
	if inner.Kind() == reflect.Slice && inner.Elem().Kind() == reflect.Struct {
		panic("sending a list of objects is not supported yet: " + of.String())
	}
	return v
}

func dartClass(of reflect.Type, sent, received bool) string {
	name := contractName(of)
	var parameters, declared, read, write strings.Builder
	for _, f := range contractFields(of) {
		words := strings.Split(f.key, "_")
		for i := range words[1:] {
			words[i+1] = strings.ToUpper(words[i+1][:1]) + words[i+1][1:]
		}
		id, kind := strings.Join(words, ""), dartType(f.of)
		if f.optional {
			fmt.Fprintf(&parameters, "    this.%s,\n", id)
			kind = strings.TrimSuffix(kind, "?") + "?"
			fmt.Fprintf(&read, "    %s: json['%s'] == null ? null : %s,\n", id, f.key, dartRead(f.of, "json['"+f.key+"']"))
			if sent {
				fmt.Fprintf(&write, "    '%s': ?%s,\n", f.key, dartWrite(f.of, id, true))
			}
		} else {
			fmt.Fprintf(&parameters, "    required this.%s,\n", id)
			fmt.Fprintf(&read, "    %s: %s,\n", id, dartRead(f.of, "json['"+f.key+"']"))
			if sent {
				fmt.Fprintf(&write, "    '%s': %s,\n", f.key, dartWrite(f.of, id, false))
			}
		}
		fmt.Fprintf(&declared, "  final %s %s;\n", kind, id)
	}
	out := "class " + name + " {\n  const " + name + "({\n" + parameters.String() + "  });\n"
	if received {
		out += "\n  factory " + name + ".fromJson(Map json) => " + name + "(\n" + read.String() + "  );\n"
	}
	out += "\n" + declared.String()
	if sent {
		out += "\n  Map<String, Object?> toJson() => {\n" + write.String() + "  };\n"
	}
	return out + "}\n"
}

func nodeType(of reflect.Type) string {
	if of == rawJSON {
		return "any"
	}
	switch of.Kind() {
	case reflect.String:
		return "string"
	case reflect.Bool:
		return "boolean"
	case reflect.Int, reflect.Int64, reflect.Float64:
		return "number"
	case reflect.Pointer:
		return nodeType(of.Elem())
	case reflect.Slice:
		return nodeType(of.Elem()) + "[]"
	case reflect.Map:
		return "Record<string, " + nodeType(of.Elem()) + ">"
	case reflect.Struct:
		return contractName(of)
	}
	panic("no Node type for " + of.String())
}

func nodeInterface(of reflect.Type) string {
	out := "export interface " + contractName(of) + " {\n"
	for _, f := range contractFields(of) {
		mark := ""
		if f.optional {
			mark = "?"
		}
		out += "\t" + f.key + mark + ": " + nodeType(f.of) + ";\n"
	}
	return out + "}\n"
}
