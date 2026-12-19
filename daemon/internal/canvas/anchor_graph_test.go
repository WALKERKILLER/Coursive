package canvas

import (
	"bytes"
	"encoding/json"
	"testing"
)

func TestAnchorRoundTrip(t *testing.T) {
	original := []byte(`{"version":9,"objects":[{"id":"q","anchor_links":[{"id":"e","source":{"kind":"text","card":"q","start":0,"end":2,"quote":"🌱","later":42},"target":{"kind":"card","card":"t"},"relation":"define","preview":"meaning","future":true}]}]}`)
	var d StudyDocument
	if e := json.Unmarshal(original, &d); e != nil {
		t.Fatal(e)
	}
	links := d.Objects[0].Links()
	if len(links) != 1 {
		t.Fatal(links)
	}
	l := links[0].Source
	moved, ok := l.Relocate("a🌱")
	if !ok || moved.Start != 1 || moved.End != 3 {
		t.Fatal(moved)
	}
	if _, ok = l.Relocate("x🌱🌱"); ok {
		t.Fatal("ambiguous")
	}
	l.End = 1
	l.Quote = ""
	if _, ok = l.Relocate("🌱"); ok {
		t.Fatal("split surrogate")
	}
	b, e := json.Marshal(d)
	if e != nil || !bytes.Contains(b, []byte(`"future":true`)) || !bytes.Contains(b, []byte(`"later":42`)) {
		t.Fatal(string(b), e)
	}
}
