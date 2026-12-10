package server

import (
	"encoding/json"
	"net/http"
	"os"
	"testing"

	"github.com/walkerkiller/coursive/daemon/internal/store"
)

func TestConfirmedTimelinePreservesNewerIndexAndPortableEdits(t *testing.T) {
	s, call := scheduleFixture(t)
	ctx := t.Context()
	if err := s.St.UpsertCourse(ctx, store.Course{ID: "os", Title: "操作系统"}); err != nil {
		t.Fatal(err)
	}
	if err := s.St.UpsertLectures(ctx, []store.Lecture{{ID: "first", CourseID: "os", Title: "第一课", DurationS: 120}}); err != nil {
		t.Fatal(err)
	}
	const outline = "/api/lectures/first/timeline"
	put := func(path string, body any, want int) []store.Chapter {
		t.Helper()
		raw, err := json.Marshal(body)
		if err != nil {
			t.Fatal(err)
		}
		w := call(http.MethodPut, path, string(raw))
		if w.Code != want {
			t.Fatalf("PUT %s: got %d want %d: %s", path, w.Code, want, w.Body.String())
		}
		var out []store.Chapter
		if want == 200 && json.Unmarshal(w.Body.Bytes(), &out) != nil {
			t.Fatalf("invalid outline: %s", w.Body.String())
		}
		return out
	}
	guard := func(base []store.Chapter, title string, want int) []store.Chapter {
		t.Helper()
		return put(outline+"/confirmed", map[string]any{"base": base, "text": "00:00-01:00：" + title}, want)
	}
	first := guard([]store.Chapter{}, "初稿", http.StatusOK)
	current := put(outline, map[string]any{"text": "00:00-01:00：手动改过"}, http.StatusOK)
	lec, err := s.St.Lecture(ctx, "first")
	if err != nil {
		t.Fatal(err)
	}
	file := s.Lib.Abs(lec.Dir + "/timeline.txt")
	guard(first, "手动改过", http.StatusConflict)
	guard([]store.Chapter{}, "过期的撤销", http.StatusConflict)
	put(outline+"/confirmed", map[string]any{"text": "00:00-01:00：没有版本"}, http.StatusBadRequest)
	const outside = "00:00-02:00：桌面 Markdown 工具改过\n"
	if err := os.WriteFile(file, []byte(outside), 0600); err != nil {
		t.Fatal(err)
	}
	guard(current, "生成的内容", http.StatusConflict)
	if raw, err := os.ReadFile(file); err != nil || string(raw) != outside {
		t.Fatalf("guarded write changed the portable outline: %s, %v", raw, err)
	}
	if got, err := s.St.Timeline(ctx, "first"); err != nil || len(got) != 1 || got[0] != current[0] {
		t.Fatalf("guarded write changed the indexed outline: %+v, %v", got, err)
	}
	if _, err := s.Lib.Reindex(ctx); err != nil {
		t.Fatal(err)
	}
	current, err = s.St.Timeline(ctx, "first")
	if err != nil || len(current) != 1 || current[0].Title != "桌面 Markdown 工具改过" {
		t.Fatalf("reindex did not see the portable edit: %+v, %v", current, err)
	}
	final := guard(current, "这次确认过的新大纲", http.StatusOK)
	if len(final) != 1 || final[0].Title != "这次确认过的新大纲" || final[0].EndMs != 60000 {
		t.Fatalf("unexpected canonical chapter: %+v", final)
	}
}
