package pluginfabric

import (
	"encoding/json"
	"os"
	"reflect"
	"testing"
)

func TestSelectionWire(t *testing.T) {
	data, err := os.ReadFile("testdata/selection/cases.json")
	if err != nil {
		t.Fatal(err)
	}
	var cases []struct {
		Name  string
		Valid bool
		Value json.RawMessage
	}
	if err = json.Unmarshal(data, &cases); err != nil {
		t.Fatal(err)
	}
	for _, c := range cases {
		t.Run(c.Name, func(t *testing.T) {
			s, err := ParseSelection(c.Value)
			if (err == nil) != c.Valid {
				t.Fatalf("valid=%v, err=%v", c.Valid, err)
			}
			if c.Valid {
				b, err := json.Marshal(s)
				if err != nil {
					t.Fatal(err)
				}
				var want, got any
				if json.Unmarshal(c.Value, &want) != nil || json.Unmarshal(b, &got) != nil || !reflect.DeepEqual(want, got) {
					t.Fatalf("lost selection data: %s", b)
				}
			}
		})
	}
}

func TestLearningRequirements(t *testing.T) {
	data, err := os.ReadFile("testdata/valid-learning.json")
	if err != nil {
		t.Fatal(err)
	}
	m, err := Parse(data)
	if err != nil {
		t.Fatal(err)
	}
	want := []ManifestRequirement{{Service: "speech.speak", Version: "^1"}, {Service: "document.parse", Version: "^1", Optional: true}}
	if !reflect.DeepEqual(m.Coursive.Requires, want) {
		t.Fatalf("requirements: %#v", m.Coursive.Requires)
	}
}
