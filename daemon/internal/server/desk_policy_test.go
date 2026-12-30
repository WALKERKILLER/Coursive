package server

import (
	"encoding/json"
	"os"
	"testing"
)

func TestSchemaParity(t *testing.T) {
	raw, err := os.ReadFile("../../../agent/src/tool-registry/public.snapshot.json")
	if err != nil {
		t.Fatal(err)
	}
	var contract struct {
		Scoped []string
		App    []struct {
			Name        string
			InputSchema struct {
				Properties map[string]json.RawMessage
				Required   []string
			}
		}
	}
	if err = json.Unmarshal(raw, &contract); err != nil {
		t.Fatal(err)
	}
	// agent/src/go-tool-contract-parity.test.mjs locks the snapshot itself.
	names := map[string]bool{}
	for _, tool := range contract.App {
		names[tool.Name] = true
	}
	for name := range deskPolicies {
		if !names[name] {
			t.Errorf("%s has a policy but is not public", name)
		}
	}
	for _, name := range contract.Scoped {
		if !names[name] {
			t.Errorf("scoped tool %s is not public", name)
		}
	}
	for _, tool := range contract.App {
		policy, ok := deskPolicies[tool.Name]
		if !ok {
			t.Errorf("%s has no policy", tool.Name)
		}
		n, p := tool.Name, tool.InputSchema.Properties
		if (n != "locate" && toolCapability(n) == 0) ||
			(p["task_id"] != nil) != policy.receipt ||
			(policy.receipt && p["request_id"] == nil) ||
			(toolCapability(n) == workspaceContent && p["canvas_id"] == nil) {
			t.Errorf("capability or receipt mismatch: %s", n)
		}
		for _, arg := range tool.InputSchema.Required {
			if p[arg] == nil {
				t.Errorf("%s missing %s", n, arg)
			}
		}
	}
}
