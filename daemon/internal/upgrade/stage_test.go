package upgrade

import (
	"bytes"
	"context"
	"crypto/sha256"
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"

	"github.com/walkerkiller/coursive/daemon/internal/spaces"
	"github.com/walkerkiller/coursive/daemon/internal/testfixture/v4"
	"github.com/walkerkiller/coursive/daemon/internal/upgrade/internal/legacy"
)

func stageFixture(t *testing.T) (string, string, Ledger) {
	t.Helper()
	source := v4.Build(t)
	l, err := Stage(t.Context(), source, source, "shared-library", nil)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { os.RemoveAll(source + ".migrating") })
	if _, err := Verify(t.Context(), source, source+".migrating"); err != nil {
		t.Fatal(err)
	}
	return source, source + ".migrating", l
}

func TestUpgradeDeterministic(t *testing.T) {
	_, first, a := stageFixture(t)
	_, second, b := stageFixture(t)
	if a.MappingDigest != b.MappingDigest || !reflect.DeepEqual(a.Outputs, b.Outputs) {
		t.Fatal("roots disagree")
	}
	x, err := os.ReadFile(filepath.Join(first, ledgerName))
	if err != nil {
		t.Fatal(err)
	}
	y, err := os.ReadFile(filepath.Join(second, ledgerName))
	if err != nil || !bytes.Equal(x, y) {
		t.Fatal("non-deterministic ledger", err)
	}
	if a.Counts.Canvases != 2 || a.Counts.Conversations != 1 || a.Counts.Cards != 5 || a.Counts.Strokes != 1 {
		t.Fatal(a.Counts)
	}
	if err := filepath.WalkDir(first, func(name string, d fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if strings.Contains(d.Name(), ":") || d.Name() == "notebook.json" || d.Name() == "study-canvas.json" {
			return errors.New(name)
		}
		return nil
	}); err != nil {
		t.Fatal(err)
	}
}

func TestUpgradeAnchorClosure(t *testing.T) {
	source, dst, l := stageFixture(t)
	if l.Counts.Anchors < 6 || l.Counts.Links < 8 {
		t.Fatal(l.Counts)
	}
	for _, item := range l.Inputs {
		if item.Role != "chat" {
			continue
		}
		raw, err := os.ReadFile(filepath.Join(dst, item.To))
		if err != nil {
			t.Fatal(err)
		}
		for _, want := range []string{"unfinished", "缓存失效复习", "写回策略", "coursive://material/", "[^e2]", "stroke_ids", "?ink=1"} {
			if !bytes.Contains(raw, []byte(want)) {
				t.Fatalf("missing %q", want)
			}
		}
		if bytes.Contains(raw, []byte("outline_proposal")) {
			t.Fatal("runtime outline survived")
		}
	}
	note := filepath.Join(source, "courses/c/l/notes/Review-n.md")
	if err := os.WriteFile(note, []byte("changed"), 0600); err != nil {
		t.Fatal(err)
	}
	if _, err := Verify(t.Context(), source, dst); err == nil {
		t.Fatal("accepted stale candidate")
	}
}

func TestUpgradeMediaDedup(t *testing.T) {
	src, dst, l := stageFixture(t)
	count := 0
	for _, f := range l.Outputs {
		if strings.HasSuffix(f.Name, ".mp4") {
			count++
		}
	}
	if count != 1 || l.Counts.Deduplicated < 2 {
		t.Fatalf("media copies=%d %+v", count, l.Counts)
	}
	root, err := os.OpenRoot(dst)
	if err != nil {
		t.Fatal(err)
	}
	defer root.Close()
	g, err := spaces.Open(root)
	if err != nil {
		t.Fatal(err)
	}
	for _, m := range g.Materials {
		if strings.HasSuffix(m.Path, ".mp4") {
			if err := root.WriteFile(g.Spaces[m.SpaceID].Dir()+"/"+m.Path, []byte("damaged"), 0600); err != nil {
				t.Fatal(err)
			}
		}
	}
	if _, err := Verify(t.Context(), src, dst); err == nil {
		t.Fatal("media tampering accepted")
	}
}

func TestUpgradeCrashMatrix(t *testing.T) {
	for _, stage := range []string{"inventory", "canvases", "files", "verify"} {
		t.Run(stage, func(t *testing.T) {
			root := v4.Build(t)
			source, err := os.OpenRoot(root)
			if err != nil {
				t.Fatal(err)
			}
			defer source.Close()
			before, err := legacy.Scan(t.Context(), source)
			if err != nil {
				t.Fatal(err)
			}
			ctx, cancel := context.WithCancel(t.Context())
			defer cancel()
			_, err = Stage(ctx, root, root, "shared-library", func(s string, i, total int) {
				if s == stage {
					cancel()
				}
			})
			if !errors.Is(err, context.Canceled) {
				t.Fatalf("unexpected interrupt: %v", err)
			}
			after, err := legacy.Scan(t.Context(), source)
			if err != nil || !reflect.DeepEqual(before, after) {
				t.Fatal("source modified", err)
			}
			if _, err = os.Stat(root + ".migrating"); !os.IsNotExist(err) {
				t.Fatal("stale shadow", err)
			}
		})
	}
}
func TestUnresolvedStrokeAborts(t *testing.T) {
	src := v4.Build(t)
	name := filepath.Join(src, "courses/c/l/study-conversations/chat.json")
	data, err := os.ReadFile(name)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(name, bytes.ReplaceAll(data, []byte(`"stroke"`), []byte(`"removed"`)), 0600); err != nil {
		t.Fatal(err)
	}
	if _, err := Stage(t.Context(), src, src, "shared-library", nil); err == nil || !strings.Contains(err.Error(), "unresolved") {
		t.Fatalf("expected broken reference: %v", err)
	}
}

// A note citing a slide that was never downloaded, or a lecture deleted
// since, still upgrades: the link opens the nearest surviving target.
func TestDanglingLegacyLinksAreRedirected(t *testing.T) {
	src := v4.Build(t)
	name := filepath.Join(src, "courses/c/l/notes/Review-n.md")
	data, err := os.ReadFile(name)
	if err != nil {
		t.Fatal(err)
	}
	data = append(data, "\n![PPT 9](coursive://slide/L/9) [gone](coursive://lecture/absent)\n"...)
	if err := os.WriteFile(name, data, 0600); err != nil {
		t.Fatal(err)
	}
	l, err := Stage(t.Context(), src, src, "shared-library", nil)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { os.RemoveAll(src + ".migrating") })
	if _, err := Verify(t.Context(), src, src+".migrating"); err != nil {
		t.Fatal(err)
	}
	want := []Repair{{Kind: "links_redirected", Missing: "lecture", Count: 1}, {Kind: "links_redirected", Missing: "slide", Count: 1}}
	if !reflect.DeepEqual(l.Repairs, want) {
		t.Fatalf("repairs %+v", l.Repairs)
	}
	dst, err := os.OpenRoot(src + ".migrating")
	if err != nil {
		t.Fatal(err)
	}
	defer dst.Close()
	var links spaces.LinkCodec
	if err := spaces.Read(dst, spaces.AliasesFile, &links); err != nil {
		t.Fatal(err)
	}
	g, err := spaces.Open(dst)
	if err != nil {
		t.Fatal(err)
	}
	var personal string
	for _, s := range g.Spaces {
		if s.Title == "个人空间" {
			personal = spaces.URI("space", s.ID)
		}
	}
	if lecture := links.Aliases["lecture/L"]; lecture == "" || links.Aliases["slide/L/9"] != lecture {
		t.Fatalf("slide fallback %q, lecture %q", links.Aliases["slide/L/9"], lecture)
	}
	if links.Aliases["lecture/absent"] != personal {
		t.Fatalf("lecture fallback %q", links.Aliases["lecture/absent"])
	}
}

// A course re-added into a second folder keeps its ID; both folders become
// the one Space instead of refusing the library.
func TestDuplicateCourseFoldersMerge(t *testing.T) {
	src := v4.Build(t)
	for rel, data := range map[string]string{
		"courses/c-copy/course.json":    `{"schema":"coursive/course@1","id":"C","title":"Course C","source":"sync"}`,
		"courses/c-copy/notes/extra.md": "# extra\n",
	} {
		name := filepath.Join(src, filepath.FromSlash(rel))
		if err := os.MkdirAll(filepath.Dir(name), 0700); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(name, []byte(data), 0600); err != nil {
			t.Fatal(err)
		}
	}
	l, err := Stage(t.Context(), src, src, "shared-library", nil)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { os.RemoveAll(src + ".migrating") })
	if _, err := Verify(t.Context(), src, src+".migrating"); err != nil {
		t.Fatal(err)
	}
	if want := []Repair{{Kind: "course_merged", Path: "courses/c-copy"}}; !reflect.DeepEqual(l.Repairs, want) {
		t.Fatalf("repairs %+v", l.Repairs)
	}
	dst, err := os.OpenRoot(src + ".migrating")
	if err != nil {
		t.Fatal(err)
	}
	defer dst.Close()
	g, err := spaces.Open(dst)
	if err != nil {
		t.Fatal(err)
	}
	var course *spaces.Space
	for _, s := range g.Spaces {
		if s.Title == "Course C" {
			if course != nil {
				t.Fatal("course split across Spaces")
			}
			course = &s
		}
	}
	if course == nil || len(course.Sources) < 2 {
		t.Fatalf("merged course %+v", course)
	}
	found := false
	fs.WalkDir(dst.FS(), course.Dir(), func(name string, d fs.DirEntry, err error) error {
		found = found || err == nil && strings.HasSuffix(name, "extra.md")
		return nil
	})
	if !found {
		t.Fatal("note from the second folder missing from the course Space")
	}
}

func TestSessionOwnershipAndLocalConversationIDs(t *testing.T) {
	src := v4.Build(t)
	nb := "notebooks/0123456789abcdef0123456789abcdef"
	for rel, body := range map[string]string{
		nb + "/study-conversations/chat.json": `{"id":"chat","draft":"second","turns":[]}`,
		"agent/sessions/old_assistant.jsonl":  "{\"type\":\"session\",\"id\":\"assistant\"}\n{\"text\":\"[Watch](coursive://lecture/L?t=2)\"}\n",
	} {
		name := filepath.Join(src, rel)
		if err := os.MkdirAll(filepath.Dir(name), 0700); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(name, []byte(body), 0600); err != nil {
			t.Fatal(err)
		}
	}
	dst := filepath.Join(t.TempDir(), "library")
	l, err := Stage(t.Context(), src, dst, "shared-library", nil)
	if err != nil {
		t.Fatal(err)
	}
	if l.Counts.Conversations != 3 {
		t.Fatalf("missing conversation: %+v", l.Counts)
	}
	if _, err = Verify(t.Context(), src, dst+".migrating"); err != nil {
		t.Fatal(err)
	}
}

func TestExistingBackupAndShadowAreUntouched(t *testing.T) {
	src := v4.Build(t)
	shadow := src + ".migrating"
	if err := os.Mkdir(shadow, 0700); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { os.RemoveAll(shadow) })
	if err := os.WriteFile(filepath.Join(shadow, "owned"), []byte("private"), 0600); err != nil {
		t.Fatal(err)
	}
	if _, err := Stage(t.Context(), src, src, "shared-library", nil); !errors.Is(err, fs.ErrExist) {
		t.Fatal(err)
	}
	if got, err := os.ReadFile(filepath.Join(shadow, "owned")); err != nil || string(got) != "private" {
		t.Fatal("existing shadow was modified")
	}
}

func TestArchivedProposalBecomesReadableTurn(t *testing.T) {
	raw, e := os.ReadFile("testdata/outline-turn-result.json")
	if e != nil {
		t.Fatal(e)
	}
	turn := append([]byte(`{"task":"propose_outline","result":`), raw...)
	out, e := (&legacy.Tree{}).Rewrite(nil, append(turn, '}'))
	if e != nil {
		t.Fatal(e)
	}
	for _, key := range []string{"## 缓存失效", "## 课堂补充", "## 待确认的手写标记", "t_{penalty}", "[^e1]"} {
		if !bytes.Contains(out, []byte(key)) {
			t.Fatal("missing", key)
		}
	}
	if bytes.Contains(out, []byte("outline_proposal")) || bytes.Contains(out, []byte("propose_outline")) {
		t.Fatal("legacy state retained")
	}
}

func TestRecoveryIsNotLiveAndDeskRecordsRemainAddressable(t *testing.T) {
	source := v4.Build(t)
	const obsolete = `{"object_id":"removed","kind":"text","quote":"unchanged"}`
	desk := "study-drafts/" + strings.Repeat("a", 32) + ".json"
	reading := "study-reading/" + strings.Repeat("b", 64) + "/000000000000.json"
	for name, value := range map[string]string{
		".sync-trash/folder/library/courses/c/l/previous.json": obsolete,
		".sync-conflicts/previous.json":                        obsolete,
		v4.Lecture + "/study-canvas.pre-v7.json":               obsolete,
		v4.Lecture + "/" + desk:                                "{}",
		v4.Lecture + "/" + reading:                             "{}",
		v4.Lecture + "/study-memory.json":                      "{}",
	} {
		file := filepath.Join(source, name)
		if err := os.MkdirAll(filepath.Dir(file), 0700); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(file, []byte(value), 0600); err != nil {
			t.Fatal(err)
		}
	}
	dst := filepath.Join(t.TempDir(), "current")
	if _, err := Stage(t.Context(), source, dst, "library", nil); err != nil {
		t.Fatal(err)
	}
	dst += ".migrating"
	l, err := Verify(t.Context(), source, dst)
	if err != nil {
		t.Fatal(err)
	}
	recovery, records := 0, 0
	for _, file := range l.Inputs {
		if file.Role == "recovery" {
			data, err := os.ReadFile(filepath.Join(dst, file.To))
			if err != nil || string(data) != obsolete || !strings.HasPrefix(file.To, "migration/recovery/") {
				t.Fatal("missing recovery", err)
			}
			recovery++
		}
		for _, suffix := range []string{desk, reading, "study-memory.json"} {
			if strings.HasSuffix(file.To, "/"+suffix) && strings.Contains(file.To, "/canvases/") {
				records++
			}
		}
	}
	if recovery != 3 || records != 3 {
		t.Fatal(recovery, records)
	}
}

func TestMissingCitationRequiresMatchingCaptureOrPage(t *testing.T) {
	for _, mode := range []string{"capture", "page", "wrong-digest", "different-region", "absent-page"} {
		t.Run(mode, func(t *testing.T) {
			src := v4.Build(t)
			read := func(name string) []byte {
				d, e := os.ReadFile(filepath.Join(src, v4.Lecture, name))
				if e != nil {
					t.Fatal(e)
				}
				return d
			}
			write := func(name string, data []byte) {
				if e := os.WriteFile(filepath.Join(src, v4.Lecture, name), data, 0600); e != nil {
					t.Fatal(e)
				}
			}
			const anchor = `{"id":"e","kind":"pdf","workspace_id":"lec:L","object_id":"deleted","document_id":"doc","page":1,"region":[0,0,0.25,0.25],"fingerprint":"a"}`
			body := `{"id":"history","turns":[{"result":{"sources":[` + anchor + `]}}]}`
			write("study-conversations/history.json", []byte(body))
			png := read("slides/1.png")
			const base = "study-assets/doc/"
			if mode == "page" || mode == "absent-page" {
				f := "page-1.png"
				if mode == "absent-page" {
					f = "page-2.png"
				}
				write(base+f, png)
				write(base+"page-1.json", []byte(`{"file":"`+v4.Lecture+"/"+base+f+`","count":2,"height":8,"width":8}`))
			} else {
				write(base+"crop.png", png)
				hash := fmt.Sprintf("%x", sha256.Sum256(png))
				a := anchor
				if mode == "wrong-digest" {
					hash = strings.Repeat("0", 64)
				}
				if mode == "different-region" {
					a = strings.ReplaceAll(a, "0.25", "0.5")
				}
				write(base+"crop.json", []byte(`{"resource":"`+v4.Lecture+"/"+base+`crop.png","sha256":"`+hash+`","selection":{"sources":[`+a+`]}}`))
			}
			active := filepath.Join(t.TempDir(), "library")
			l, err := Stage(t.Context(), src, active, "sample", nil)
			if mode != "page" && mode != "capture" {
				if err == nil || !strings.Contains(err.Error(), "unresolved anchor") {
					t.Fatalf("accepted wrong target: %v", err)
				}
				return
			}
			if err != nil || l.Counts.Snapshots == 0 {
				t.Fatal(l.Counts, err)
			}
			if _, err := Verify(t.Context(), src, active+".migrating"); err != nil {
				t.Fatal(err)
			}
		})
	}
}

// Lease files, folder markers, creation receipts and the generated guide are
// not materials.
func TestInternalFilesStayOutOfMaterials(t *testing.T) {
	src := v4.Build(t)
	for rel, data := range map[string]string{
		".slides-download-ab.lock":                 "",
		".courseware-parse.lock":                   "",
		"creation-receipts/note/agent-note-1.json": `{"schema":"coursive/creation-receipt@1","kind":"note","entity_id":"agent-note-1"}`,
		"README.md": "# Coursive 课程库\n",
		"courses/c/materials/录像/.coursive-directory": "",
	} {
		name := filepath.Join(src, filepath.FromSlash(rel))
		if err := os.MkdirAll(filepath.Dir(name), 0700); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(name, []byte(data), 0600); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := Stage(t.Context(), src, src, "shared-library", nil); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { os.RemoveAll(src + ".migrating") })
	if _, err := Verify(t.Context(), src, src+".migrating"); err != nil {
		t.Fatal(err)
	}
	dst, err := os.OpenRoot(src + ".migrating")
	if err != nil {
		t.Fatal(err)
	}
	defer dst.Close()
	g, err := spaces.Open(dst)
	if err != nil {
		t.Fatal(err)
	}
	for _, s := range g.Spaces {
		for _, m := range s.Materials {
			if strings.HasSuffix(m.Path, ".lock") || strings.Contains(m.Path, "agent-note") || strings.HasSuffix(m.Path, "README.md") || strings.HasSuffix(m.Path, "coursive-directory") {
				t.Fatalf("internal file filed as material: %s", m.Path)
			}
		}
	}
	if _, err := dst.Stat("creation-receipts/note/agent-note-1.json"); err != nil {
		t.Fatal(err)
	}
}
