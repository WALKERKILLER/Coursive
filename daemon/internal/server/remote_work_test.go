package server

import (
	"encoding/json"
	"net/http"
	"net/url"
	"strings"
	"testing"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/devicelink"
	"github.com/walkerkiller/coursive/daemon/internal/jobs"
	"github.com/walkerkiller/coursive/daemon/internal/store"
)

type workFixture struct {
	t                   *testing.T
	desk, phone         *Server
	deskLink, phoneLink *devicelink.Node
}

func newWorkFixture(t *testing.T) *workFixture {
	t.Helper()
	exchange := t.TempDir()
	f := &workFixture{t: t, desk: folderIntegratedServer(t, exchange), phone: folderIntegratedServer(t, exchange)}
	for _, s := range []*Server{f.desk, f.phone} {
		seedCourse(t, s, "math", "Math")
		seedLecture(t, s, "math", "limits", "Limits")
		syncIntegrated(t, s)
	}
	f.desk.Jobs = jobs.New(f.desk.St, f.desk.Lib, nil, nil, nil, f.desk.Bus) // Queues, but runs nothing.
	var address string
	f.deskLink, address = linkNode(t, f.desk, f.desk.Data.Roots.Data)
	f.phoneLink, _ = linkNode(t, f.phone, f.phone.Data.Roots.Data)
	f.phoneLink.Name = func() string { return "Phone" }
	f.deskLink.Name = func() string { return "Desk" }
	f.phone.Data.Link = f.phoneLink
	pairNodes(t, f.deskLink, address, f.phoneLink, devicelink.Grants{})
	return f
}

func (f *workFixture) allow(grants devicelink.Grants) {
	f.t.Helper()
	if err := f.deskLink.Allow(f.phoneLink.ID(), grants); err != nil {
		f.t.Fatal(err)
	}
	if err := f.phoneLink.Hello(f.t.Context(), f.deskLink.ID()); err != nil {
		f.t.Fatal(err)
	}
}

func (f *workFixture) ask(kinds ...string) []workItem {
	f.t.Helper()
	args := []map[string]string{}
	for _, kind := range kinds {
		args = append(args, map[string]string{"lecture_id": "limits", "kind": kind})
	}
	var out workList
	homeJSON(f.t, f.phone, "POST", "/api/devices/work", map[string]any{"device_id": f.deskLink.ID(), "capability": "download.start", "args": args}, &out)
	return out.Work
}

func (f *workFixture) work() map[string]workItem {
	f.t.Helper()
	var out workList
	homeJSON(f.t, f.phone, "GET", "/api/devices/work", nil, &out)
	byKind := map[string]workItem{}
	for _, item := range out.Work {
		byKind[item.Kind] = item
	}
	return byKind
}

func (f *workFixture) reaches(kind, state string) {
	f.t.Helper()
	eventually(f.t, kind+" "+state, func() bool { f.phone.work.poke(); return f.work()[kind].State == state })
}

func (f *workFixture) jobs() []store.Job {
	f.t.Helper()
	list, err := f.desk.St.Jobs(f.t.Context())
	if err != nil {
		f.t.Fatal(err)
	}
	return list
}

func (f *workFixture) finish(kind, state, why string) {
	f.t.Helper()
	j, err := f.desk.St.Job(f.t.Context(), "limits-"+kind)
	if err == nil {
		j.State, j.Error = state, why
		err = f.desk.St.PutJob(f.t.Context(), j)
	}
	if err != nil {
		f.t.Fatal(err)
	}
}

func TestAnotherDeviceRunsADownload(t *testing.T) {
	f := newWorkFixture(t)
	// Pairing alone lets nothing run, however it is asked.
	homeRequest(t, f.phone, "POST", "/api/devices/work", []byte(`{"device_id":"`+f.deskLink.ID()+`","capability":"download.start","args":[{"lecture_id":"limits","kind":"slides"}]}`), 400)
	direct := workRequest{"direct", "download.start", json.RawMessage(`{"lecture_id":"limits","kind":"slides"}`), 60_000}
	if status, err := f.phoneLink.Call(t.Context(), f.deskLink.ID(), http.MethodPost, workPath, direct, nil); err != nil || status != http.StatusForbidden {
		t.Fatalf("without the grant: %d %v", status, err)
	}

	f.allow(devicelink.Grants{Run: true})
	go f.phone.FollowWork(t.Context(), f.phoneLink)
	if asked := f.ask("slides", "transcript", "slides"); len(asked) != 2 || asked[0].Title != "Limits" {
		t.Fatalf("asked: %+v", asked)
	}
	f.reaches("slides", workAccepted)
	f.reaches("transcript", workAccepted)
	if list := f.jobs(); len(list) != 2 {
		t.Fatalf("jobs: %+v", list)
	}
	if again := f.ask("slides"); len(again) != 2 {
		t.Fatalf("the same request twice: %+v", again)
	}

	// The result is reported when its files are here, not when the job ended.
	if err := f.desk.Lib.SaveTranscript(t.Context(), "limits", []store.Segment{{StartMs: 5, EndMs: 500, Text: "epsilon"}}, "fixture"); err != nil {
		t.Fatal(err)
	}
	f.finish("transcript", "done", "")
	f.reaches("transcript", workArriving)
	syncIntegrated(t, f.desk)
	syncIntegrated(t, f.phone)
	f.reaches("transcript", workDone)

	f.finish("slides", "failed", "没有登录课程平台")
	f.reaches("slides", workFailed)
	if got := f.work()["slides"]; got.Reason != "没有登录课程平台" {
		t.Fatalf("reason: %+v", got)
	}
	var left workList
	homeJSON(t, f.phone, "DELETE", "/api/devices/work", nil, &left)
	if len(left.Work) != 0 {
		t.Fatalf("finished requests stay: %+v", left)
	}

	// What the other device already has needs no job.
	f.ask("transcript")
	f.reaches("transcript", workDone)
	if list := f.jobs(); len(list) != 2 {
		t.Fatalf("a finished download ran again: %+v", list)
	}
}

func TestARequestToAnotherDeviceRunsAtMostOnce(t *testing.T) {
	f := newWorkFixture(t)
	f.allow(devicelink.Grants{Run: true})
	from := devicelink.Device{ID: f.phoneLink.ID(), Name: "Phone"}
	accept := func(id, args string, left int64) workOutcome {
		t.Helper()
		out, err := f.desk.acceptWork(t.Context(), from, workRequest{id, "download.start", json.RawMessage(args), left})
		if err != nil {
			t.Fatal(err)
		}
		return out
	}
	slides := `{"lecture_id":"limits","kind":"slides"}`
	if out := accept("late", slides, 0); out.State != workExpired || len(f.jobs()) != 0 {
		t.Fatalf("an expired request: %+v", out)
	}
	for _, args := range []string{`{"lecture_id":"limits","kind":"video"}`, `{"lecture_id":"limits"}`, `{"lecture_id":"limits","kind":"slides","path":"/"}`, `[]`} {
		if out := accept("bad", args, 60_000); out.State != workRefused {
			t.Fatalf("%s: %+v", args, out)
		}
	}
	if out, _ := f.desk.acceptWork(t.Context(), from, workRequest{"other", "download.delete_files", json.RawMessage(slides), 60_000}); out.State != workRefused {
		t.Fatalf("a capability that is not remote: %+v", out)
	}
	if out := accept("unseen", `{"lecture_id":"other","kind":"slides"}`, 60_000); out.State != workRefused {
		t.Fatalf("a lecture that is not there: %+v", out)
	}

	// The computer stored the request, and its answer was lost.
	asked := f.ask("slides")[0]
	row, err := f.phone.St.RemoteWorkByID(t.Context(), true, f.deskLink.ID(), asked.ID)
	if err != nil {
		t.Fatal(err)
	}
	if _, err = f.phone.St.MoveRemoteWork(t.Context(), row, workUnknown, "", 0); err != nil {
		t.Fatal(err)
	}
	if out := accept(asked.ID, slides, 60_000); out.State != workAccepted {
		t.Fatalf("first: %+v", out)
	}
	if out := accept(asked.ID, `{"lecture_id":"limits","kind":"transcript"}`, 60_000); out.State != workRefused {
		t.Fatalf("another operation under the same ID: %+v", out)
	}
	if err := f.desk.Jobs.Cancel(t.Context(), "limits-slides"); err != nil {
		t.Fatal(err)
	}
	go f.phone.FollowWork(t.Context(), f.phoneLink)
	f.reaches("slides", workFailed)
	if out := accept(asked.ID, slides, 60_000); out.State != workFailed {
		t.Fatalf("a repeated ID ran again: %+v", out)
	}
	if list := f.jobs(); len(list) != 1 || list[0].State != "canceled" {
		t.Fatalf("jobs: %+v", list)
	}

	// Another one never arrived. It is sent once, with the same ID.
	asked = f.ask("transcript")[1]
	f.reaches("transcript", workAccepted)
	if _, err := f.desk.St.RemoteWorkByID(t.Context(), false, f.phoneLink.ID(), asked.ID); err != nil {
		t.Fatal(err)
	}

	// The outcome stays readable after the grant ended, and nothing new starts.
	f.allow(devicelink.Grants{})
	var known map[string]workOutcome
	status, err := f.phoneLink.Call(t.Context(), f.deskLink.ID(), http.MethodGet, workPath+"?id="+url.QueryEscape(asked.ID), nil, &known)
	if err != nil || status != http.StatusOK || known[asked.ID].State != workAccepted {
		t.Fatalf("after the grant ended: %d %v %+v", status, err, known)
	}
}

func TestARequestWaitsForAnUnreachableDevice(t *testing.T) {
	f := newWorkFixture(t)
	f.allow(devicelink.Grants{Run: true})
	f.deskLink.Close()
	go f.phone.FollowWork(t.Context(), f.phoneLink)
	for _, item := range f.ask("slides", "transcript") {
		if item.Name == "" || item.Expires < time.Now().Add(23*time.Hour).UnixMilli() {
			t.Fatalf("item: %+v", item)
		}
	}
	// Dialing fails, so nothing was sent and both stay cancellable.
	time.Sleep(50 * time.Millisecond)
	f.reaches("slides", workWaiting)
	var left workList
	homeJSON(t, f.phone, "DELETE", "/api/devices/work/"+f.work()["slides"].ID, nil, &left)
	if len(left.Work) != 1 || left.Work[0].Kind != "transcript" {
		t.Fatalf("after canceling: %+v", left)
	}
	if _, err := f.phone.St.DB.Exec("UPDATE device.remote_work SET expires_at=1"); err != nil {
		t.Fatal(err)
	}
	f.reaches("transcript", workExpired)
	if len(f.jobs()) != 0 {
		t.Fatal("something ran")
	}
	if err := f.phoneLink.Remove(f.deskLink.ID()); err != nil {
		t.Fatal(err)
	}
	if got := f.work()["transcript"]; got.State != workExpired || strings.TrimSpace(got.Name) != "" {
		t.Fatalf("after removing the device: %+v", got)
	}
}

// Coming back to the app and handing over work both look for the devices at
// once. The next regular attempt is 20 seconds away.
func TestComingBackLooksForTheDevices(t *testing.T) {
	f := newWorkFixture(t)
	go f.phoneLink.Run(t.Context())
	offers := func() devicelink.Grants { return f.phoneLink.Devices().Paired[0].Offers }
	settled := func(grants devicelink.Grants, signal func()) {
		t.Helper()
		if err := f.deskLink.Allow(f.phoneLink.ID(), grants); err != nil {
			t.Fatal(err)
		}
		if time.Sleep(1200 * time.Millisecond); offers() == grants {
			t.Fatal("learned without a signal")
		}
		signal()
		eventually(t, "the new grants", func() bool { return offers() == grants })
	}
	eventually(t, "the first contact", func() bool { return f.phoneLink.Devices().Paired[0].State == "online" })
	time.Sleep(200 * time.Millisecond)
	resume := func(action string) func() {
		return func() { homeJSON(t, f.phone, "POST", "/api/sync/"+action, nil, nil) }
	}
	settled(devicelink.Grants{Run: true}, resume("resume"))
	settled(devicelink.Grants{Run: true, Presence: true}, resume("run"))
	settled(devicelink.Grants{Run: true, Approve: true}, func() { f.ask("slides") })
}
