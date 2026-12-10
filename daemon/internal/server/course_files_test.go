package server

import (
	"context"
	"encoding/json"
	"errors"
	"net/http/httptest"
	"net/url"
	"os"
	"path"
	"path/filepath"
	"strings"
	"testing"

	"github.com/walkerkiller/coursive/daemon/internal/agent"
	"github.com/walkerkiller/coursive/daemon/internal/events"
	"github.com/walkerkiller/coursive/daemon/internal/library"
	"github.com/walkerkiller/coursive/daemon/internal/store"
)

func TestCourseFileRoutesAndFormerFileURL(t *testing.T) {
	ctx := context.Background()
	root := t.TempDir()
	st, err := store.Open(filepath.Join(root, "library.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	if err := st.UpsertCourse(ctx, store.Course{ID: "c", Title: "课程"}); err != nil {
		t.Fatal(err)
	}
	if err := st.UpsertLectures(ctx, []store.Lecture{{ID: "l", CourseID: "c", Title: "第一节"}}); err != nil {
		t.Fatal(err)
	}
	lib, err := library.Open(root, st)
	if err != nil {
		t.Fatal(err)
	}
	a, err := lib.ImportCourseware(ctx, "l", "原名.pdf", strings.NewReader("PDF bytes"), 1024)
	if err != nil {
		t.Fatal(err)
	}
	const markdown = "文😀缓存正文"
	changed, err := lib.GenerateCourseware(ctx, a, 1024, func(_, out string) (int, string, error) {
		if err := os.Mkdir(out, 0o700); err != nil {
			return 0, "", err
		}
		return 1, "fixture", os.WriteFile(filepath.Join(out, "full.md"), []byte(markdown), 0o600)
	})
	if err != nil || !changed {
		t.Fatalf("publish = %t, %v", changed, err)
	}
	assets, err := lib.Courseware(ctx, "l")
	if err != nil || len(assets) != 1 {
		t.Fatalf("courseware = %+v, %v", assets, err)
	}
	md := library.CoursewareInfo(assets[0]).Parse.MD
	s := &Server{Token: "fixture", St: st, Lib: lib, Bus: events.New(), Agent: &agent.Supervisor{}}
	handler := s.Handler()
	call := func(method, route, body string, authorized bool) *httptest.ResponseRecorder {
		t.Helper()
		r := httptest.NewRequest(method, route, strings.NewReader(body))
		if authorized {
			r.Header.Set("Authorization", "Bearer fixture")
		}
		w := httptest.NewRecorder()
		handler.ServeHTTP(w, r)
		return w
	}
	base := "/api/courses/c/material-files"
	if w := call("GET", base, "", false); w.Code != 401 {
		t.Fatal(w.Code)
	}
	w := call("GET", base+"/read?path="+url.QueryEscape(a.Path), "", true)
	var inspected struct {
		Version string `json:"version"`
	}
	if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &inspected) != nil || len(inspected.Version) != 64 {
		t.Fatal(w.Code, w.Body.String())
	}
	for query, code := range map[string]int{"page=abc&rev=" + inspected.Version: 400, "page=1&rev=" + strings.Repeat("0", 64): 409} {
		got := call("GET", "/api/lectures/l/courseware/page-preview?file="+url.QueryEscape(a.Path)+"&"+query, "", true)
		if got.Code != code {
			t.Fatalf("page preview %s: %d, want %d", query, got.Code, code)
		}
	}
	body, _ := json.Marshal(map[string]any{"edits": []library.CourseFileEdit{
		{Op: "rename", Path: a.Path, Name: "新名.pdf", Version: inspected.Version},
	}})
	w = call("POST", base+"/batches", string(body), true)
	var batch library.CourseFileBatch
	if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &batch) != nil || batch.State != "pending" {
		t.Fatal(w.Code, w.Body.String())
	}
	batchURL := "/api/material-file-batches/" + batch.ID
	if w := call("GET", batchURL, "", false); w.Code != 401 {
		t.Fatal(w.Code, w.Body.String())
	}
	checkState := func(want string) {
		t.Helper()
		w := call("GET", batchURL, "", true)
		var result map[string]string
		if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &result) != nil || len(result) != 1 || result["state"] != want {
			t.Fatalf("state %q: %d %s", want, w.Code, w.Body.String())
		}
	}
	checkState("pending")
	for range 2 {
		if w := call("POST", batchURL+"/apply", "{}", true); w.Code != 200 {
			t.Fatal(w.Code, w.Body.String())
		}
	}
	checkState("applied")
	w = call("GET", "/api/lectures/l/courseware?former_path="+url.QueryEscape("原名.pdf"), "", true)
	if w.Code != 200 || !strings.Contains(w.Body.String(), "新名.pdf") {
		t.Fatal(w.Code, w.Body.String())
	}
	newParsed := strings.Replace(path.Dir(md), "/原名.pdf.parsed/", "/新名.pdf.parsed/", 1)
	w = call("GET", "/api/lectures/l/courseware/text?offset=1&max=2&path="+url.QueryEscape(a.Path), "", true)
	var page struct {
		Text string `json:"text"`
		Dir  string `json:"dir"`
		Next int    `json:"next"`
	}
	if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &page) != nil || page.Text != "😀缓" || page.Dir != newParsed || page.Next != 3 {
		t.Fatal(w.Code, w.Body.String())
	}
	w = call("GET", "/api/lectures/l/transcript-review/context", "", true)
	if w.Code != 200 || !strings.Contains(w.Body.String(), markdown) || !strings.Contains(w.Body.String(), "新名.pdf") {
		t.Fatal(w.Code, w.Body.String())
	}
	file := (&url.URL{Path: "/files/" + a.Path}).String()
	if w := call("GET", file, "", true); w.Code != 200 || w.Body.String() != "PDF bytes" {
		t.Fatal(w.Code, w.Body.String())
	}
	file = (&url.URL{Path: "/files/" + md}).String()
	if w := call("GET", file, "", true); w.Code != 200 || w.Body.String() != markdown {
		t.Fatal(w.Code, w.Body.String())
	}
	for range 2 {
		if w := call("POST", batchURL+"/undo", "{}", true); w.Code != 200 {
			t.Fatal(w.Code, w.Body.String())
		}
	}
	checkState("undone")
	if err := os.WriteFile(lib.Abs(a.Path), []byte("PDF edit!"), 0o600); err != nil {
		t.Fatal(err)
	}
	if w := call("GET", "/api/lectures/l/courseware/text?path="+url.QueryEscape(a.Path), "", true); w.Code != 409 {
		t.Fatal(w.Code, w.Body.String())
	}
	w = call("GET", "/api/lectures/l/transcript-review/context", "", true)
	if w.Code != 200 || strings.Contains(w.Body.String(), markdown) {
		t.Fatal(w.Code, w.Body.String())
	}

	// The user's earlier reading link still opens the historical Markdown.
	legacy := library.ParsedDir(a.Path) + "/full.md"
	const older = "Historical handout"
	if err := os.WriteFile(lib.Abs(legacy), []byte(older), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := lib.SetParse(ctx, a, &library.ParseInfo{State: "done", MD: legacy}); err != nil {
		t.Fatal(err)
	}
	file = (&url.URL{Path: "/files/" + legacy, RawQuery: "token=fixture"}).String()
	if w := call("GET", file, "", false); w.Code != 200 || w.Body.String() != older {
		t.Fatalf("historical reader: %d %s", w.Code, w.Body.String())
	}
	legacyText := "/api/lectures/l/courseware/text?path=" + url.QueryEscape(a.Path)
	if w := call("GET", legacyText, "", true); w.Code != 409 || !strings.Contains(w.Body.String(), "重新解析") || strings.Contains(w.Body.String(), older) {
		t.Fatalf("legacy evidence: %d %s", w.Code, w.Body.String())
	}
	if w := call("GET", "/api/lectures/l/transcript-review/context", "", true); w.Code != 200 || strings.Contains(w.Body.String(), older) {
		t.Fatalf("transcript evidence: %d %s", w.Code, w.Body.String())
	}
	w = call("GET", base+"/read?path="+url.QueryEscape(a.Path), "", true)
	if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &inspected) != nil || len(inspected.Version) != 64 || strings.Contains(w.Body.String(), older) {
		t.Fatalf("original remains inspectable: %d %s", w.Code, w.Body.String())
	}
}

func TestNodeCourseFileCardDistinguishesSyncBusyFromPermanentConflict(t *testing.T) {
	if _, err := os.Stat(filepath.Join("..", "..", "..", "agent", "node_modules", "typebox", "package.json")); err != nil {
		if errors.Is(err, os.ErrNotExist) {
			t.Skip("cross-runtime operation test requires npm ci in agent")
		}
		t.Fatal(err)
	}
	s := folderIntegratedServer(t, t.TempDir())
	node := startAgentProcessTest(t, s, `
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { createInterface } from "node:readline";
import { Bot } from "./src/bot.mjs";
import { api } from "./src/daemon.mjs";
import { applyOperationProposal } from "./src/operate.mjs";

const input = createInterface({input: process.stdin});
const replies = input[Symbol.asyncIterator]();
const bot = new Bot(process.argv[1]);
await bot.load();
const { id } = await bot.propose({
  kind: "course_files", title: "整理资料",
  op: {type: "course_files", id: "20260101-000000000000"},
});
const before = await readFile(bot.proposalsFile, "utf8");
assert.equal((await replies.next()).value, "continue");
await assert.rejects(applyOperationProposal(id, {api, bot}), {
  status: 409, retryable: true, keepPending: true,
});
assert.equal(bot.proposal(id).state, "pending");
assert.equal(await readFile(bot.proposalsFile, "utf8"), before);
process.stdout.write("pending\n");
assert.equal((await replies.next()).value, "continue");
await assert.rejects(applyOperationProposal(id, {api, bot}), {
  status: 409, retryable: false,
});
assert.equal(bot.proposal(id).state, "failed");
const reopened = new Bot(process.argv[1]);
await reopened.load();
assert.equal(reopened.proposal(id).state, "failed");
input.close();
process.stdin.pause();
`)
	if err := s.Data.WithLibraryWrite(func() error {
		node.resume()
		node.expect("pending")
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	node.resume()
	node.wait()
}

func TestCourseReviewReusesOriginalNoteAndCard(t *testing.T) {
	ctx := context.Background()
	root := t.TempDir()
	st, err := store.Open(filepath.Join(root, "library.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	for _, c := range []store.Course{{ID: "os", Title: "操作系统"}, {ID: "other", Title: "其他课"}} {
		if err := st.UpsertCourse(ctx, c); err != nil {
			t.Fatal(err)
		}
	}
	if err := st.UpsertLectures(ctx, []store.Lecture{
		{ID: "first", CourseID: "os", Title: "第一节"},
		{ID: "next", CourseID: "os", Title: "另一节"},
		{ID: "outside", CourseID: "other", Title: "外课"},
	}); err != nil {
		t.Fatal(err)
	}
	lib, err := library.Open(root, st)
	if err != nil {
		t.Fatal(err)
	}
	s := &Server{Token: "fixture", St: st, Lib: lib, Bus: events.New(), Agent: &agent.Supervisor{}}
	handler := s.Handler()
	call := func(endpoint, body, token string, code int) map[string]string {
		t.Helper()
		request := httptest.NewRequest("POST", "/api/courses/os/"+endpoint, strings.NewReader(body))
		request.Header.Set("Authorization", "Bearer "+token)
		w := httptest.NewRecorder()
		handler.ServeHTTP(w, request)
		if w.Code != code {
			t.Fatalf("HTTP %d, wanted %d: %s", w.Code, code, w.Body.String())
		}
		var result map[string]string
		if err := json.Unmarshal(w.Body.Bytes(), &result); err != nil {
			t.Fatal(err)
		}
		return result
	}
	const body = `{"lecture_id":"first","body":"## 进程\n[课堂原文](coursive://lecture/first?t=20)"}`
	call("review-handout", body, "wrong", 401)
	call("review-handout", `{"lecture_id":"outside","body":"外课"}`, "fixture", 400)
	created := call("review-handout", body, "fixture", 200)
	call("material-folder", `{"name":"../test"}`, "fixture", 400)
	folder := call("material-folder", `{"name":"历年试卷"}`, "fixture", 200)
	if again := call("material-folder", `{"name":"历年试卷"}`, "fixture", 200); again["path"] != folder["path"] {
		t.Fatal("retry created a different folder")
	}
	note, err := st.Note(ctx, created["note_id"])
	if err != nil || !strings.HasSuffix(note.Path, ".md") || !strings.Contains(note.Body, "coursive://lecture/first?t=20") {
		t.Fatal(note, err)
	}
	old := note.Body
	note.BaseBody, note.Body = &old, note.Body+"\n\n我的补充"
	if _, err = lib.SaveNote(ctx, note); err != nil {
		t.Fatal(err)
	}
	retry := call("review-handout", `{"lecture_id":"next","body":"这段不能覆盖学生编辑"}`, "fixture", 200)
	if retry["note_id"] != note.ID || retry["card_id"] != created["card_id"] || retry["lecture_id"] != "first" {
		t.Fatalf("retry diverged from original: %v; %v", created, retry)
	}
	d, err := lib.StudyCanvas(ctx, "first")
	if err != nil || len(d.Objects) != 2 || d.Objects[1].DocumentID != note.ID || d.Objects[1].Text != "" {
		t.Fatalf("canvas should reference the note exactly once: %+v %v", d.Objects, err)
	}
	res, err := lib.StudyContext(ctx, "first", library.StudyContextRequest{Revision: d.Revision, Objects: []string{created["card_id"]}})
	if err != nil || len(res.Sources) != 1 || !strings.Contains(res.Sources[0].Text, "我的补充") {
		t.Fatalf("selection did not read the latest canonical note: %+v %v", res.Sources, err)
	}
}

func TestStaleScheduleApprovalPreservesUserEdit(t *testing.T) {
	ctx := context.Background()
	stPath := filepath.Join(t.TempDir(), "library.db")
	st, err := store.Open(stPath)
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	before := store.ScheduleItem{ID: "exam", Source: "user", Kind: "exam", Title: "Exam", DueDate: "2026-12-01"}
	if err := st.PutScheduleItem(ctx, before); err != nil {
		t.Fatal(err)
	}
	newer := before
	newer.Title = "Rescheduled exam"
	if err := st.PutScheduleItem(ctx, newer); err != nil {
		t.Fatal(err)
	}
	after := before
	after.DueDate = "2026-12-05"
	lib, err := library.Open(filepath.Dir(stPath), st)
	if err != nil {
		t.Fatal(err)
	}
	if err := lib.SaveScheduleItem(ctx, after, &before); !errors.Is(err, store.ErrScheduleChanged) {
		t.Fatal(err)
	}
	body, err := json.Marshal(map[string]any{"base": before, "due_date": after.DueDate})
	if err != nil {
		t.Fatal(err)
	}
	r := httptest.NewRequest("PATCH", "/api/schedule/exam", strings.NewReader(string(body)))
	r.SetPathValue("id", "exam")
	_, err = (&Server{St: st}).patchSchedule(httptest.NewRecorder(), r)
	if e, ok := err.(apiError); !ok || e.Code != 409 {
		t.Fatal(err)
	}
	current, err := st.ScheduleItem(ctx, "exam")
	if err != nil || current.Title != newer.Title || current.DueDate != before.DueDate {
		t.Fatal(current, err)
	}
}
