package canvasfiles

import (
	"slices"
	"strings"
	"testing"
)

func TestTipsArriveWithTheirContent(t *testing.T) {
	desk, phone := openTestStore(t), openTestStore(t)
	first := saveTestStore(t, desk, View{}, fixture)
	transfer(t, desk, phone, "")
	tips, err := ReadTips(desk, Tips{})
	if err != nil || !slices.Equal(tips.IDs, first.Heads) {
		t.Fatalf("tips %v, heads %v: %v", tips.IDs, first.Heads, err)
	}
	second := saveTestStore(t, desk, first, strings.Replace(fixture, "independent", "written on the desk", 1))
	next, err := ReadTips(desk, tips)
	if err != nil || !slices.Equal(next.IDs, second.Heads) || slices.Equal(next.IDs, tips.IDs) {
		t.Fatalf("after an edit: %v, heads %v: %v", next.IDs, second.Heads, err)
	}
	shows := func(changes []string) bool {
		t.Helper()
		ok, err := Shows(phone, changes)
		if err != nil {
			t.Fatal(err)
		}
		return ok
	}
	if !shows(tips.IDs) || shows(next.IDs) {
		t.Fatal("only the first version is there")
	}
	// Sync can deliver a change before the content it names.
	transfer(t, desk, phone, "cards/")
	if shows(next.IDs) {
		t.Fatal("a change without its content counted")
	}
	transfer(t, desk, phone, "")
	if !shows(next.IDs) {
		t.Fatal("the whole change is there")
	}
	// An edit made here on top still includes what the desk wrote.
	current, err := ReadAt(phone, "")
	if err != nil {
		t.Fatal(err)
	}
	saveTestStore(t, phone, current, strings.Replace(string(current.Document), "original", "edited here", 1))
	if !shows(next.IDs) {
		t.Fatal("a later edit hid the version it builds on")
	}
}
