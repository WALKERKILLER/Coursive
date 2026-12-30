package canvasfiles

import (
	"encoding/json"
	"io/fs"
	"os"
	"strings"
	"testing"
)

func auditBoard(t *testing.T, parts *os.Root) Audit {
	t.Helper()
	board, err := os.OpenRoot(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { board.Close() })
	if err = board.Mkdir(Directory, 0o700); err != nil {
		t.Fatal(err)
	}
	copied, err := board.OpenRoot(Directory)
	if err != nil {
		t.Fatal(err)
	}
	defer copied.Close()
	transfer(t, parts, copied, "")
	before := fileList(t, board)
	audit, err := Verify(board)
	if err != nil {
		t.Fatal(err)
	}
	if after := fileList(t, board); after != before {
		t.Fatalf("verify changed the files:\n%s\n%s", before, after)
	}
	out, err := json.Marshal(audit)
	if err != nil {
		t.Fatal(err)
	}
	for _, private := range []string{"original", "independent", "手改", "stroke/", "0.33", "/"} {
		if strings.Contains(string(out), private) {
			t.Fatalf("report contains %q: %s", private, out)
		}
	}
	return audit
}

func fileList(t *testing.T, root *os.Root) string {
	t.Helper()
	var out strings.Builder
	err := fs.WalkDir(root.FS(), ".", func(name string, d fs.DirEntry, err error) error {
		if err != nil || d.IsDir() {
			return err
		}
		data, err := root.ReadFile(name)
		out.WriteString(name + " " + digest(data) + "\n")
		return err
	})
	if err != nil {
		t.Fatal(err)
	}
	return out.String()
}

// Two devices edit the same card and different cards, then one of them goes on
// from the merged canvas.
func twoDeviceHistory(t *testing.T) (*os.Root, []View) {
	t.Helper()
	a, b := openTestStore(t), openTestStore(t)
	base := saveTestStore(t, a, View{}, fixture)
	transfer(t, a, b, "")
	left := saveTestStore(t, a, base, strings.Replace(fixture, "original", "手改甲", 1))
	right := saveTestStore(t, b, base, strings.NewReplacer("original", "手改丙", "independent", "手改乙").Replace(fixture))
	transfer(t, b, a, "")
	merged, err := ReadAt(a, "")
	if err != nil {
		t.Fatal(err)
	}
	last := saveTestStore(t, a, merged, strings.Replace(string(merged.Document), "手改乙", "手改丁", 1))
	return a, []View{base, left, right, last}
}

func TestVerifyAcceptsConcurrentDevices(t *testing.T) {
	root, views := twoDeviceHistory(t)
	audit := auditBoard(t, root)
	if !audit.Valid() || audit.Changes != 4 || len(audit.Heads) != 1 || audit.Heads[0] != views[3].Heads[0] {
		t.Fatalf("%+v %+v", audit, audit.FirstFailure)
	}
	other := openTestStore(t)
	saveTestStore(t, other, View{}, strings.Replace(fixture, "original", "another start", 1))
	transfer(t, other, root, "")
	if audit = auditBoard(t, root); !audit.Valid() || audit.Changes != 5 || len(audit.Heads) != 2 {
		t.Fatalf("two heads: %+v %+v", audit, audit.FirstFailure)
	}
}

func TestVerifyNamesTheFirstFailure(t *testing.T) {
	card := "cards/" + digest([]byte("a"))
	body := digest([]byte("手改甲"))
	for _, test := range []struct {
		name   string
		damage func(t *testing.T, root *os.Root, views []View)
		at     int
		reason string
		part   string
	}{
		{"damaged card", func(t *testing.T, root *os.Root, views []View) {
			write(t, root, blobPath(card, views[1].parts[card]), "{}")
		}, 1, reasonDamagedPart, "cards"},
		{"missing body", func(t *testing.T, root *os.Root, _ []View) {
			remove(t, root, blobPath("bodies/"+digest([]byte("a")), body))
		}, 1, reasonMissingPart, "bodies"},
		{"missing parent", func(t *testing.T, root *os.Root, views []View) {
			remove(t, root, "changes/"+views[2].Heads[0]+".json")
		}, 3, reasonMissingParent, ""},
		{"damaged change", func(t *testing.T, root *os.Root, views []View) {
			write(t, root, "changes/"+views[2].Heads[0]+".json", "{}")
		}, 2, reasonDamagedChange, ""},
	} {
		t.Run(test.name, func(t *testing.T) {
			root, views := twoDeviceHistory(t)
			test.damage(t, root, views)
			audit := auditBoard(t, root)
			if audit.Valid() || audit.MatchesCurrent || audit.FirstFailure == nil {
				t.Fatalf("%+v", audit)
			}
			if f := audit.FirstFailure; f.Change != views[test.at].Heads[0] || f.Reason != test.reason || f.Part != test.part {
				t.Fatalf("%+v", f)
			}
		})
	}
}

// A part replaced by a later change still belongs to the history, although the
// canvas opens without it.
func TestVerifyFindsDamageThatTheCanvasNoLongerShows(t *testing.T) {
	root := openTestStore(t)
	base := saveTestStore(t, root, View{}, fixture)
	saveTestStore(t, root, base, strings.Replace(fixture, "original", "手改甲", 1))
	remove(t, root, blobPath("bodies/"+digest([]byte("a")), digest([]byte("original"))))
	if v, err := ReadAt(root, ""); err != nil || v.Incomplete {
		t.Fatal(v, err)
	}
	if audit := auditBoard(t, root); audit.Valid() || audit.FirstFailure.Change != base.Heads[0] {
		t.Fatalf("%+v", audit)
	}
}

func TestVerifyRejectsAnImpossibleDocument(t *testing.T) {
	root := openTestStore(t)
	base := saveTestStore(t, root, View{}, fixture)
	// Every hash is right, but the card file belongs to another card.
	wrong := "cards/" + digest([]byte("someone else"))
	data, err := root.ReadFile(blobPath("cards/"+digest([]byte("b")), base.parts["cards/"+digest([]byte("b"))]))
	if err != nil {
		t.Fatal(err)
	}
	if err = publish(root, blobPath(wrong, digest(data)), data); err != nil {
		t.Fatal(err)
	}
	body := digest([]byte("independent"))
	if err = publish(root, blobPath("bodies/"+digest([]byte("someone else")), body), []byte("independent")); err != nil {
		t.Fatal(err)
	}
	raw, err := json.Marshal(change{SchemaVersion: SchemaVersion, Parents: base.Heads, Parts: map[string]string{wrong: digest(data)}})
	if err != nil {
		t.Fatal(err)
	}
	if err = publish(root, "changes/"+digest(raw)+".json", raw); err != nil {
		t.Fatal(err)
	}
	audit := auditBoard(t, root)
	if f := audit.FirstFailure; f == nil || f.Change != digest(raw) || f.Reason != reasonInvalidDocument {
		t.Fatalf("%+v", f)
	}
}

func write(t *testing.T, root *os.Root, name, data string) {
	t.Helper()
	if err := root.WriteFile(name, []byte(data), 0o600); err != nil {
		t.Fatal(err)
	}
}

func remove(t *testing.T, root *os.Root, name string) {
	t.Helper()
	if err := root.Remove(name); err != nil {
		t.Fatal(err)
	}
}
