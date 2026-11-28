package canvasfiles

import (
	"bytes"
	"encoding/json"
	"errors"
	"io/fs"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
)

const fixture = `{"version":8,"revision":3,"layers":[{"id":"main"}],"future":{"preserve":true},"objects":[{"id":"a","type":"text","text":"original","references":[3]},{"id":"b","type":"text","text":"independent"}],"strokes":[{"id":"stroke/一","points":[[2,4,0.33]]}],"plugin_objects":[]}`

func openTestStore(t *testing.T) *os.Root {
	t.Helper()
	r, e := os.OpenRoot(t.TempDir())
	if e != nil {
		t.Fatal(e)
	}
	t.Cleanup(func() { r.Close() })
	return r
}
func transfer(t *testing.T, from, to *os.Root, omit string) {
	t.Helper()
	err := fs.WalkDir(from.FS(), ".", func(name string, d fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if d.IsDir() {
			return to.MkdirAll(name, 0700)
		}
		if omit != "" && strings.Contains(name, omit) {
			return nil
		}
		data, err := from.ReadFile(name)
		if err != nil {
			return err
		}
		if old, e := to.ReadFile(name); e == nil && !bytes.Equal(old, data) {
			t.Fatalf("mutable file %s", name)
		}
		return to.WriteFile(name, data, 0600)
	})
	if err != nil {
		t.Fatal(err)
	}
}
func saveTestStore(t *testing.T, r *os.Root, v View, body string) View {
	t.Helper()
	got, e := Save(r, v, []byte(body))
	if e != nil {
		t.Fatal(e)
	}
	return got
}
func equalDocument(t *testing.T, a, b []byte) {
	t.Helper()
	var x, y any
	if json.Unmarshal(a, &x) != nil || json.Unmarshal(b, &y) != nil || !reflect.DeepEqual(x, y) {
		t.Fatalf("different documents:\n%s\n%s", a, b)
	}
}
func TestMergeOfflineCanvasesAndRecoverEachHead(t *testing.T) {
	a, b := openTestStore(t), openTestStore(t)
	initial := saveTestStore(t, a, View{}, fixture)
	equalDocument(t, initial.Document, []byte(fixture))
	transfer(t, a, b, "")
	left := saveTestStore(t, a, initial, strings.Replace(fixture, "original", "手改甲", 1))
	right := saveTestStore(t, b, initial, strings.Replace(fixture, "independent", "手改乙", 1))
	transfer(t, a, b, "")
	transfer(t, b, a, "")
	merged, err := ReadAt(a, "")
	if err != nil || len(merged.Heads) != 2 || merged.Incomplete {
		t.Fatal(merged, err)
	}
	want := strings.NewReplacer("original", "手改甲", "independent", "手改乙").Replace(fixture)
	equalDocument(t, merged.Document, []byte(want))
	for _, old := range []View{initial, left, right} {
		v, e := ReadAt(a, old.Heads[0])
		if e != nil {
			t.Fatal(e)
		}
		equalDocument(t, v.Document, old.Document)
	}
	if _, e := Save(a, left, left.Document); !errors.Is(e, ErrConflict) {
		t.Fatal("stale overwrite", e)
	}
	again := saveTestStore(t, a, merged, want)
	if again.Token != merged.Token {
		t.Fatal("retry created a revision")
	}
}

func TestPartialTransferAndSameCardRecovery(t *testing.T) {
	a, b := openTestStore(t), openTestStore(t)
	base := saveTestStore(t, a, View{}, fixture)
	transfer(t, a, b, "")
	first := saveTestStore(t, a, base, strings.Replace(fixture, "original", "changed A", 1))
	transfer(t, a, b, "bodies/")
	incomplete, e := ReadAt(b, "")
	if e != nil || !incomplete.Incomplete || incomplete.Token != base.Token {
		t.Fatal(incomplete, e)
	}
	if _, e := Save(b, incomplete, []byte(fixture)); !errors.Is(e, ErrIncomplete) {
		t.Fatal(e)
	}
	c := openTestStore(t)
	// Build a fresh second device from the original revision alone.
	otherBase := saveTestStore(t, c, View{}, fixture)
	second := saveTestStore(t, c, otherBase, strings.Replace(fixture, "original", "changed B", 1))
	transfer(t, c, b, "")
	transfer(t, a, b, "")
	v, e := ReadAt(b, "")
	if e != nil || v.Incomplete || len(v.Heads) != 2 {
		t.Fatal(v, e)
	}
	for _, branch := range []View{first, second} {
		old, e := ReadAt(b, branch.Heads[0])
		if e != nil {
			t.Fatal(e)
		}
		equalDocument(t, old.Document, branch.Document)
	}
}

func TestMovingOneCardPublishesNoInkOrBodies(t *testing.T) {
	r := openTestStore(t)
	base := saveTestStore(t, r, View{}, fixture)
	next := saveTestStore(t, r, base, strings.Replace(fixture, `"type":"text"`, `"type":"text","x":25`, 1))
	raw, e := os.ReadFile(filepath.Join(r.Name(), "changes", next.Heads[0]+".json"))
	if e != nil {
		t.Fatal(e)
	}
	var c change
	if json.Unmarshal(raw, &c) != nil || len(c.Parts) != 1 {
		t.Fatal(string(raw))
	}
	for k := range c.Parts {
		if !strings.HasPrefix(k, "cards/") {
			t.Fatal(k)
		}
	}
}

func TestConcurrentDeleteAndStrokeEditsMergeByEntity(t *testing.T) {
	a, b := openTestStore(t), openTestStore(t)
	initial := strings.Replace(fixture, `"points":[[2,4,0.33]]}`, `"points":[[2,4,0.33]]},{"id":"second","points":[[3,3,0.5]]}`, 1)
	base := saveTestStore(t, a, View{}, initial)
	transfer(t, a, b, "")
	left := strings.Replace(initial, `{"id":"a","type":"text","text":"original","references":[3]},`, "", 1)
	left = strings.Replace(left, "2,4,0.33", "4,4,0.33", 1)
	right := strings.NewReplacer("independent", "edited independently", "3,3,0.5", "6,6,0.5").Replace(initial)
	saveTestStore(t, a, base, left)
	saveTestStore(t, b, base, right)
	transfer(t, a, b, "")
	v, e := ReadAt(b, "")
	if e != nil {
		t.Fatal(e)
	}
	want := strings.NewReplacer("independent", "edited independently", "3,3,0.5", "6,6,0.5").Replace(left)
	equalDocument(t, v.Document, []byte(want))
}

func TestRollbackRetainsNewNotesAndEarlierClientChanges(t *testing.T) {
	r := openTestStore(t)
	if e := r.WriteFile(LegacyFile, []byte(fixture), 0600); e != nil {
		t.Fatal(e)
	}
	base, e := Migrate(r)
	if e != nil {
		t.Fatal(e)
	}
	newText := strings.Replace(fixture, "original", "lesson edited after migration", 1)
	v, e := SaveCurrent(r, base.Token, []byte(newText))
	if e != nil {
		t.Fatal(e)
	}
	other := []byte(strings.Replace(fixture, "original", "older device edit", 1))
	if e = r.WriteFile(LegacyFile, other, 0600); e != nil {
		t.Fatal(e)
	}
	if _, e = Rollback(r); e != nil {
		t.Fatal(e)
	}
	live, e := r.ReadFile(LegacyFile)
	if e != nil {
		t.Fatal(e)
	}
	equalDocument(t, live, v.Document)
	recovery, e := r.ReadFile("study-recovery/" + digest(other) + ".json")
	if e != nil || !bytes.Equal(recovery, other) {
		t.Fatal(e)
	}
	again, e := Migrate(r)
	if e != nil || again.Token != v.Token {
		t.Fatal(again.Token, v.Token, e)
	}
}

func TestActivationArrivesBeforeItsParts(t *testing.T) {
	source, target := openTestStore(t), openTestStore(t)
	if err := source.WriteFile(LegacyFile, []byte(fixture), 0600); err != nil {
		t.Fatal(err)
	}
	migrated, err := Migrate(source)
	if err != nil {
		t.Fatal(err)
	}
	for _, name := range []string{LegacyFile, marker} {
		data, err := source.ReadFile(name)
		if err != nil {
			t.Fatal(err)
		}
		if err := target.WriteFile(name, data, 0600); err != nil {
			t.Fatal(err)
		}
	}
	view, err := Current(target)
	if err != nil || !view.Incomplete || string(view.Document) != fixture {
		t.Fatal(view.Incomplete, err)
	}
	if _, err := SaveCurrent(target, view.Token, view.Document); !errors.Is(err, ErrIncomplete) {
		t.Fatal(err)
	}
	if _, err := Rollback(target); !errors.Is(err, ErrIncomplete) {
		t.Fatal(err)
	}
	transfer(t, source, target, "")
	complete, err := Current(target)
	if err != nil || complete.Incomplete || complete.Token != migrated.Token {
		t.Fatal(complete.Token, err)
	}
}
