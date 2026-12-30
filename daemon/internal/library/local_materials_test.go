package library

import (
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"

	"github.com/walkerkiller/coursive/daemon/internal/courses"
	"github.com/walkerkiller/coursive/daemon/internal/store"
)

func TestLocalMaterialsDescribeWhatThisDeviceHolds(t *testing.T) {
	l, ctx := newTestLibrary(t)
	check := func(err error) {
		t.Helper()
		if err != nil {
			t.Fatal(err)
		}
	}
	check(l.Store.UpsertCourse(ctx, store.Course{ID: "c", Title: "课程"}))
	check(l.Store.UpsertLectures(ctx, []store.Lecture{
		{ID: "one", CourseID: "c", Title: "第一节", Date: "2026-09-01", HasPlayback: true},
		{ID: "two", CourseID: "c", Title: "第二节", Date: "2026-09-08", HasPlayback: true},
	}))
	pdf, err := l.ImportCourseware(ctx, "one", "讲义.pdf", strings.NewReader("pdf"), 1024)
	check(err)
	_, lec, _, err := l.EnsureLecture(ctx, "one")
	check(err)
	write := func(rel, body string) {
		t.Helper()
		file := filepath.Join(l.Root, filepath.FromSlash(rel))
		check(os.MkdirAll(filepath.Dir(file), 0o700))
		check(os.WriteFile(file, []byte(body), 0o600))
	}
	write(lec.Dir+"/slides/0001.jpg", "a")
	write(lec.Dir+"/slides/0002.jpg", "b")
	write(lec.Dir+"/notes.txt", "text")
	check(l.Store.ReplaceSlides(ctx, "one", []store.Slide{{Idx: 1, Path: lec.Dir + "/slides/0001.jpg"}, {Idx: 2, Path: lec.Dir + "/slides/0002.jpg"}}))
	check(l.Store.PutAsset(ctx, store.Asset{LectureID: "one", Kind: "slides", Path: lec.Dir + "/slides", Bytes: 2}))
	// The index of a synchronized library can name a recording another device holds.
	check(l.Store.PutAsset(ctx, store.Asset{LectureID: "one", Kind: "video", Path: lec.Dir + "/video.mp4", Bytes: 9}))

	got, err := l.LocalMaterials(ctx, "c", courses.LocalMaterialQuery{})
	check(err)
	items := map[string]courses.LocalMaterial{}
	for _, item := range got.Items {
		items[item.Name] = item
	}
	if got.Total != 4 || len(got.Lectures) != 2 {
		t.Fatalf("listing = %+v", got)
	}
	if v := items["讲义.pdf"]; !v.Here || v.Kind != "document" || v.Parse != "none" || v.LectureID != "one" ||
		got.Folder+"/"+v.FolderPath != pdf.Path || !slices.Equal(v.Uses, []string{"read_pages", "parse"}) {
		t.Errorf("document = %+v", v)
	}
	if v := items["slides"]; v.Images != 2 || !slices.Equal(v.Uses, []string{"view_slides"}) {
		t.Errorf("slides = %+v", v)
	}
	if v := items["video.mp4"]; v.Here || len(v.Uses) != 0 {
		t.Errorf("absent recording = %+v", v)
	}
	if v := items["notes.txt"]; v.Kind != "text" || !slices.Equal(v.Uses, []string{"read_text"}) {
		t.Errorf("loose text = %+v", v)
	}
	two, one := got.Lectures[0], got.Lectures[1] // newest first
	if one.ID != "one" || one.Here["video"] != 0 || one.Here["document"] != 1 || !slices.Equal(one.Downloads, []string{"video"}) {
		t.Errorf("first lecture = %+v", one)
	}
	if len(two.Here) != 0 || !slices.Equal(two.Downloads, []string{"video"}) {
		t.Errorf("empty lecture = %+v", two)
	}

	page, err := l.LocalMaterials(ctx, "c", courses.LocalMaterialQuery{Lecture: "one", Limit: 3})
	check(err)
	if len(page.Items) != 3 || page.NextOffset != 3 || len(page.Lectures) != 1 {
		t.Errorf("page = %+v", page)
	}
	filtered, err := l.LocalMaterials(ctx, "c", courses.LocalMaterialQuery{Kind: "slides"})
	check(err)
	if filtered.Total != 1 || len(filtered.Lectures) != 1 || filtered.Lectures[0].Here["document"] != 1 {
		t.Errorf("filtered = %+v", filtered)
	}
	if _, err := l.LocalMaterials(ctx, "c", courses.LocalMaterialQuery{Lecture: "elsewhere"}); err == nil {
		t.Error("a lecture of another course was accepted")
	}
}
