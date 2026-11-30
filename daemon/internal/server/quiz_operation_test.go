package server

import (
	"encoding/json"
	"net/http"
	"testing"

	"github.com/walkerkiller/coursive/daemon/internal/store"
)

func TestQuizOperationHTTPRecoversTheSameQuiz(t *testing.T) {
	s, call := scheduleFixture(t)
	const endpoint = "/api/quiz-operations/stablecard1"
	const data = `{"title":"进程练习","source":"agent","questions":[{"stem":"哪个是进程？","ref":"coursive://lecture/one?t=0","answer":0,"options":[{"text":"运行实例","rationale":"运行实例有自己的状态"},{"text":"静态程序","rationale":"静态程序保存在文件里"}]}]}`
	status := func(created bool) {
		t.Helper()
		var out struct{ Created bool }
		w := call(http.MethodGet, endpoint, "")
		if err := json.Unmarshal(w.Body.Bytes(), &out); w.Code != 200 || err != nil || out.Created != created {
			t.Fatalf("quiz operation status: %d %s", w.Code, w.Body.String())
		}
	}
	status(false)
	events, unsubscribe := s.Bus.Subscribe()
	defer unsubscribe()
	var id string
	for range 2 {
		w := call(http.MethodPost, endpoint, data)
		var quiz store.Quiz
		if err := json.Unmarshal(w.Body.Bytes(), &quiz); w.Code != 200 || err != nil || quiz.ID == "" || id != "" && quiz.ID != id {
			t.Fatalf("save/replay: %d %s", w.Code, w.Body.String())
		}
		id = quiz.ID
	}
	if len(events) != 1 {
		t.Fatalf("reported %d creations for one quiz", len(events))
	}
	status(true)
	if w := call(http.MethodDelete, "/api/quizzes/"+id, ""); w.Code != 200 {
		t.Fatalf("delete: %d %s", w.Code, w.Body.String())
	}
	status(true)
	if w := call(http.MethodPost, endpoint, data); w.Code != http.StatusGone {
		t.Fatalf("retry after manual delete: %d %s", w.Code, w.Body.String())
	}
}
