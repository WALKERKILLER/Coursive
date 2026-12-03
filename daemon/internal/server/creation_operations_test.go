package server

import (
	"encoding/json"
	"net/http"
	"strings"
	"testing"

	"github.com/walkerkiller/coursive/daemon/internal/store"
)

func TestQuizOperationHTTPRecoversTheSameQuiz(t *testing.T) {
	s, call := scheduleFixture(t)
	const endpoint = "/api/creation-operations/quiz/stablecard1"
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
	for _, method := range []string{http.MethodGet, http.MethodPost} {
		if w := call(method, endpoint, data); w.Code != http.StatusGone {
			t.Fatalf("%s after manual delete: %d %s", method, w.Code, w.Body.String())
		}
	}
}

func TestNoteCreationHTTPReplaysTheEditedNote(t *testing.T) {
	_, call := scheduleFixture(t)
	const endpoint = "/api/creation-operations/note/stablecard2"
	const proposal = `{"title":"笔记","body":"草稿","source":"agent"}`
	save := func(method, path, body string) store.Note {
		t.Helper()
		w := call(method, path, body)
		var note store.Note
		if err := json.Unmarshal(w.Body.Bytes(), &note); w.Code != 200 || err != nil || note.ID == "" {
			t.Fatalf("note request: %d %s", w.Code, w.Body.String())
		}
		return note
	}
	first := save(http.MethodPost, endpoint, proposal)
	updates, _ := json.Marshal(store.Note{ID: first.ID, Title: "我改的标题", Body: "我的正文", Source: "agent"})
	edited := save(http.MethodPut, "/api/notes", string(updates))
	recovered := save(http.MethodPost, endpoint, proposal)
	if recovered != edited || !strings.Contains(recovered.Path, "我改的标题") {
		t.Fatalf("did not preserve current note: %+v vs %+v", recovered, edited)
	}
	if w := call(http.MethodDelete, "/api/notes/"+first.ID, ""); w.Code != http.StatusOK {
		t.Fatalf("delete: %d %s", w.Code, w.Body.String())
	}
	if w := call(http.MethodGet, endpoint, ""); w.Code != http.StatusGone {
		t.Fatalf("note status after delete: %d %s", w.Code, w.Body.String())
	}
	if w := call(http.MethodPost, "/api/creation-operations/unknown/stablecard2", proposal); w.Code != http.StatusBadRequest {
		t.Fatalf("unexpected create kind: %d", w.Code)
	}
}
