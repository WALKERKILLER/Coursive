package library

import (
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestSkillExportRefreshesCoursewareMarkdown(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := t.Context()
	original, err := l.ImportCourseware(ctx, "one", "课件.pdf", strings.NewReader("original A"), 1024)
	if err != nil {
		t.Fatal(err)
	}
	legacy, err := l.ImportCourseware(ctx, "one", "旧课件.pdf", strings.NewReader("legacy"), 1024)
	if err != nil {
		t.Fatal(err)
	}
	legacyDir := ParsedDir(legacy.Path)
	if _, _, err := writeCoursewareFixture(l.Abs(legacyDir), "Legacy Markdown"); err != nil {
		t.Fatal(err)
	}
	if err := l.SetParse(ctx, legacy, &ParseInfo{State: "done", Pages: 3, MD: legacyDir + "/full.md"}); err != nil {
		t.Fatal(err)
	}
	generate := func(heading string) string {
		t.Helper()
		changed, err := l.GenerateCourseware(ctx, original, 1024, func(_, out string) (int, string, error) {
			return writeCoursewareFixture(out, heading)
		})
		if err != nil || !changed {
			t.Fatalf("parse = %t, %v", changed, err)
		}
		asset, err := l.coursewareAt(ctx, "one", original.Path)
		if err != nil {
			t.Fatal(err)
		}
		return l.Abs(CoursewareInfo(asset).Parse.MD)
	}
	before := generate("Markdown A")
	lec, err := l.Store.Lecture(ctx, "one")
	if err != nil {
		t.Fatal(err)
	}
	dst := t.TempDir()
	materials := filepath.Join(dst, "raw", "操作系统", l.lectureDirName(lec), "原始数据", "materials")
	parsed := filepath.Join(materials, "课件.pdf.md")
	read := func(file, want string) {
		t.Helper()
		if got, err := os.ReadFile(file); err != nil || !strings.HasPrefix(string(got), want) {
			t.Fatalf("%s = %q, %v, want prefix %q", file, got, err, want)
		}
	}
	export := func() {
		t.Helper()
		if n, err := l.ExportSkill(ctx, dst); err != nil || n != 1 {
			t.Fatalf("export = %d, %v", n, err)
		}
	}

	export()
	rawDir := filepath.Dir(materials)
	body, err := os.ReadFile(filepath.Join(rawDir, "manifest.json"))
	if err != nil {
		t.Fatal(err)
	}
	var manifest struct {
		Artifacts map[string]string `json:"artifacts"`
	}
	if err := json.Unmarshal(body, &manifest); err != nil {
		t.Fatal(err)
	}
	for key, want := range map[string]string{
		"transcript_txt": filepath.Join(rawDir, "transcript", "os_one.txt"),
		"subtitle_srt":   filepath.Join(rawDir, "transcript", "os_one.srt"),
		"slides_dir":     filepath.Join(rawDir, "slides"),
		"slide_index":    filepath.Join(rawDir, "slides", "index.json"),
		"materials_dir":  materials,
	} {
		if got := manifest.Artifacts[key]; got != want {
			t.Fatalf("manifest artifact %s = %q, want %q", key, got, want)
		}
	}
	read(parsed, "Markdown A")
	oldExport := filepath.Join(materials, "旧课件.pdf.md")
	if _, err := os.Stat(oldExport); !errors.Is(err, os.ErrNotExist) {
		t.Fatalf("export published unverifiable Markdown: %v", err)
	}
	if err := os.WriteFile(oldExport, []byte("Edited old export"), 0o600); err != nil {
		t.Fatal(err)
	}
	export()
	read(oldExport, "Edited old export")
	read(filepath.Join(materials, "旧课件.pdf"), "legacy")
	unrelated := filepath.Join(materials, "随手记.md")
	if err := os.WriteFile(unrelated, []byte("personal note"), 0o600); err != nil {
		t.Fatal(err)
	}
	input := l.Abs(original.Path)
	info, err := os.Stat(input)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(input, []byte("original B"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.Chtimes(input, info.ModTime(), info.ModTime()); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(parsed, []byte("edited export"), 0o600); err != nil {
		t.Fatal(err)
	}
	if _, err := l.ExportSkill(ctx, dst); err == nil {
		t.Fatal("export treated a modified companion file as a stale copy")
	}
	read(parsed, "edited export")
	raw, err := os.ReadFile(before)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(parsed, raw, 0o600); err != nil {
		t.Fatal(err)
	}
	export()
	if _, err := os.Stat(parsed); !os.IsNotExist(err) {
		t.Fatalf("stale Markdown copy remained in refreshed export: %v", err)
	}

	// A previous version of the export hard-linked the derivative.
	if err := os.Link(before, parsed); err != nil {
		t.Fatal(err)
	}
	export()
	if _, err := os.Stat(parsed); !os.IsNotExist(err) {
		t.Fatalf("stale parse remained in refreshed export: %v", err)
	}
	read(filepath.Join(materials, "课件.pdf"), "original B")
	read(before, "Markdown A")
	read(unrelated, "personal note")
	after := generate("Markdown B")
	export()
	read(parsed, "Markdown B")
	if err := os.WriteFile(parsed, []byte("edited export"), 0o600); err != nil {
		t.Fatal(err)
	}
	read(after, "Markdown B")
	if err := os.Remove(after); err != nil {
		t.Fatal(err)
	}
	if _, err := l.ExportSkill(ctx, dst); !errors.Is(err, ErrStudyConflict) {
		t.Fatalf("export could not verify the previous output: %v", err)
	}
	read(parsed, "edited export")
}

func TestSkillExportPreservesNonRegularCoursewareDestination(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := t.Context()
	a, err := l.ImportCourseware(ctx, "one", "课件.pdf", strings.NewReader("courseware"), 1024)
	if err != nil {
		t.Fatal(err)
	}
	lec, err := l.Store.Lecture(ctx, a.LectureID)
	if err != nil {
		t.Fatal(err)
	}
	dst := t.TempDir()
	conflict := filepath.Join(dst, "raw", "操作系统", l.lectureDirName(lec), "原始数据", "materials", "课件.pdf.md")
	if err := os.MkdirAll(conflict, 0o700); err != nil {
		t.Fatal(err)
	}
	if n, err := l.ExportSkill(ctx, dst); err != nil || n != 1 {
		t.Fatalf("an unparsed asset had no Markdown to export: %d, %v", n, err)
	}
	publishCoursewareFixture(t, l, a, 3, map[string]string{"full.md": "Courseware"})
	if _, err := l.ExportSkill(ctx, dst); err == nil {
		t.Fatal("export reported success despite the directory at its Markdown output path")
	}
	if dir, err := os.Stat(conflict); err != nil || !dir.IsDir() {
		t.Fatalf("conflicting directory disappeared: %v", err)
	}
}

func TestSkillExportKeepsLastSubtitleWhenSourceDisappears(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := t.Context()
	lec, err := l.Store.Lecture(ctx, "one")
	if err != nil {
		t.Fatal(err)
	}
	dst := t.TempDir()
	raw := filepath.Join(dst, "raw", "操作系统", l.lectureDirName(lec), "原始数据")
	subtitle := filepath.Join(raw, "transcript", "os_one.srt")
	if n, err := l.ExportSkill(ctx, dst); err != nil || n != 1 {
		t.Fatalf("initial export = %d, %v", n, err)
	}
	before, err := os.ReadFile(subtitle)
	if err != nil {
		t.Fatal(err)
	}
	manifest := filepath.Join(raw, "manifest.json")
	previousManifest, err := os.ReadFile(manifest)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.Remove(filepath.Join(l.Abs(lec.Dir), "transcript.srt")); err != nil {
		t.Fatal(err)
	}
	n, exportErr := l.ExportSkill(ctx, dst)
	after, readErr := os.ReadFile(subtitle)
	if n != 0 || !errors.Is(exportErr, os.ErrNotExist) || readErr != nil || string(after) != string(before) {
		t.Fatalf("failed export = %d, %v, subtitle preserved = %t (%v)", n, exportErr, string(after) == string(before), readErr)
	}
	if result, err := os.ReadFile(manifest); err != nil || string(result) != string(previousManifest) {
		t.Fatalf("failed export changed the previous manifest: %v", err)
	}
}

func TestSkillExportPreservesDirectoryOccupyingSubtitlePath(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := t.Context()
	lec, err := l.Store.Lecture(ctx, "one")
	if err != nil {
		t.Fatal(err)
	}
	dst := t.TempDir()
	raw := filepath.Join(dst, "raw", "操作系统", l.lectureDirName(lec), "原始数据")
	occupied := filepath.Join(raw, "transcript", "os_one.srt")
	if err := os.MkdirAll(occupied, 0o700); err != nil {
		t.Fatal(err)
	}
	if n, err := l.ExportSkill(ctx, dst); n != 0 || !errors.Is(err, ErrStudyConflict) {
		t.Fatalf("export with occupied path = %d, %v", n, err)
	}
	if info, err := os.Stat(occupied); err != nil || !info.IsDir() {
		t.Fatalf("export removed the occupied directory: %v", err)
	}
	if _, err := os.Stat(filepath.Join(raw, "manifest.json")); !errors.Is(err, os.ErrNotExist) {
		t.Fatalf("export published a manifest despite the conflict: %v", err)
	}
}

func TestSkillExportRefusesLinkedOutputDirectories(t *testing.T) {
	l, _ := reviewFixture(t)
	lec, err := l.Store.Lecture(t.Context(), "one")
	if err != nil {
		t.Fatal(err)
	}
	lectureDir := filepath.Join("raw", "操作系统", l.lectureDirName(lec))
	for name, rel := range map[string]string{
		"raw":     "raw",
		"lecture": lectureDir,
		"slides":  filepath.Join(lectureDir, "原始数据", "slides"),
	} {
		t.Run(name, func(t *testing.T) {
			dst, outside := t.TempDir(), t.TempDir()
			link := filepath.Join(dst, rel)
			if err := os.MkdirAll(filepath.Dir(link), 0o700); err != nil {
				t.Fatal(err)
			}
			if err := os.Symlink(outside, link); err != nil {
				t.Skipf("cannot create symlink for fixture: %v", err)
			}
			if n, err := l.ExportSkill(t.Context(), dst); n != 0 || !errors.Is(err, ErrStudyInvalid) {
				t.Fatalf("export through linked directory = %d, %v", n, err)
			}
			if got, err := os.ReadDir(outside); err != nil || len(got) != 0 {
				t.Fatalf("outside directory was modified: %v, %v", got, err)
			}
			if target, err := os.Readlink(link); err != nil || target != outside {
				t.Fatalf("linked directory changed: %q, %v", target, err)
			}
		})
	}
}
