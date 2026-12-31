package server

import (
	"context"
	"crypto/rand"
	"database/sql"
	"encoding/json"
	"errors"
	"net/http"
	"net/url"
	"slices"
	"sync"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/devicelink"
	"github.com/walkerkiller/coursive/daemon/internal/store"
)

// Work that one device of an owner asks another to run.
// Contract: docs/specs/0060-device-links.md

const (
	workPath  = "/link/v1/work"
	workLife  = 24 * time.Hour
	workKept  = 30 * 24 * time.Hour
	workPoll  = 3 * time.Second
	workBatch = 50
	workOpen  = 200 // unfinished requests that one device keeps
	workDaily = 500 // requests that one device may send within workLife
)

// The states of a request. The device that runs it knows stored, accepted and
// the final ones. The device that asked adds waiting, unknown and arriving.
const (
	workWaiting  = "waiting"  // not delivered
	workUnknown  = "unknown"  // sent, and no answer came back
	workStored   = "stored"   // recorded, not started
	workAccepted = "accepted" // runs there
	workArriving = "arriving" // finished there, the files are not here yet
	workDone     = "done"
	workRefused  = "refused"
	workFailed   = "failed"
	workExpired  = "expired"
)

var (
	workFinal    = []string{workDone, workRefused, workFailed, workExpired}
	workFollowed = []string{workWaiting, workUnknown, workAccepted, workArriving}
)

type remoteWork struct {
	mu   sync.Mutex // one request starts at a time
	once sync.Once
	wake chan struct{}
}

func (w *remoteWork) woken() chan struct{} {
	w.once.Do(func() { w.wake = make(chan struct{}, 1) })
	return w.wake
}

func (w *remoteWork) poke() {
	select {
	case w.woken() <- struct{}{}:
	default:
	}
}

type workRequest struct {
	ID         string          `json:"request_id"`
	Capability string          `json:"capability"`
	Args       json.RawMessage `json:"args"`
	// Left is the time until the request expires, because clocks differ.
	Left int64 `json:"expires_in_ms"`
}

type workOutcome struct {
	State    string  `json:"state"`
	Reason   string  `json:"reason,omitempty"`
	Progress float64 `json:"progress,omitempty"`
}

// remoteArgs returns the canonical form of args that c takes from another
// device, or the reason it does not.
func remoteArgs(id string, args json.RawMessage) (string, string) {
	c, err := findCapability(id)
	if err != nil || c.Remote == nil {
		return "", "这项操作不能交给其他设备"
	}
	var in map[string]any
	if json.Unmarshal(args, &in) != nil || in == nil {
		return "", "请求内容无效"
	}
	if why := c.Remote.problem(id, in); why != "" {
		return "", why
	}
	out, _ := json.Marshal(in)
	return string(out), ""
}

// ServeWork lets devices with the run grant use the capabilities marked remote.
func (s *Server) ServeWork(n *devicelink.Node) {
	n.Handle("POST "+workPath, func(g devicelink.Grants) bool { return g.Run }, func(w http.ResponseWriter, r *http.Request) {
		var in workRequest
		if json.NewDecoder(http.MaxBytesReader(w, r.Body, 8<<10)).Decode(&in) != nil || in.ID == "" || len(in.ID) > 128 {
			w.WriteHeader(http.StatusBadRequest)
			return
		}
		from, _, _ := devicelink.Peer(r)
		// The link may break now; what was stored still starts.
		out, err := s.acceptWork(context.WithoutCancel(r.Context()), from, in)
		if err != nil {
			w.WriteHeader(http.StatusInternalServerError)
			return
		}
		writeJSON(w, http.StatusOK, out)
	})
	// A device may read what became of its own requests after the grant ended.
	n.Handle("GET "+workPath, func(devicelink.Grants) bool { return true }, func(w http.ResponseWriter, r *http.Request) {
		from, _, _ := devicelink.Peer(r)
		out := map[string]workOutcome{}
		ids := r.URL.Query()["id"]
		for _, id := range ids[:min(len(ids), workBatch)] {
			row, err := s.St.RemoteWorkByID(r.Context(), false, from.ID, id)
			if errors.Is(err, sql.ErrNoRows) {
				continue
			}
			if err == nil && row.State == workStored && !n.Allowed(from.ID).Run {
				out[id] = workOutcome{State: workRefused, Reason: "那台设备不再允许在这里交给它任务"}
				_, err = s.St.MoveRemoteWork(r.Context(), row, workRefused, out[id].Reason, 0)
			} else if err == nil {
				out[id], err = s.workResult(context.WithoutCancel(r.Context()), row)
			}
			if err != nil {
				w.WriteHeader(http.StatusInternalServerError)
				return
			}
		}
		writeJSON(w, http.StatusOK, out)
	})
}

// acceptWork stores a request before it starts. The same ID never starts twice.
func (s *Server) acceptWork(ctx context.Context, from devicelink.Device, in workRequest) (workOutcome, error) {
	args, why := remoteArgs(in.Capability, in.Args)
	if why != "" {
		return workOutcome{State: workRefused, Reason: why}, nil
	}
	s.work.mu.Lock()
	row, err := s.St.RemoteWorkByID(ctx, false, from.ID, in.ID)
	if errors.Is(err, sql.ErrNoRows) {
		if in.Left <= 0 {
			s.work.mu.Unlock()
			return workOutcome{State: workExpired}, nil
		}
		now, recent := time.Now(), 0
		var held []store.RemoteWork
		if held, err = s.St.RemoteWorks(ctx, false); err == nil {
			for _, w := range held {
				if w.Device == from.ID && w.Created > now.Add(-workLife).UnixMilli() {
					recent++
				}
			}
			if recent >= workDaily {
				s.work.mu.Unlock()
				return workOutcome{State: workRefused, Reason: "今天交给那台设备的任务过多"}, nil
			}
			row = store.RemoteWork{Device: from.ID, ID: in.ID, Capability: in.Capability, Args: args, State: workStored,
				Created: now.UnixMilli(), ExpiresAt: now.Add(time.Duration(min(in.Left, workLife.Milliseconds())) * time.Millisecond).UnixMilli()}
			err = s.St.AddRemoteWork(ctx, row, workFinal, now.Add(-workKept).UnixMilli())
		}
	}
	s.work.mu.Unlock()
	if err != nil {
		return workOutcome{}, err
	}
	if row.Capability != in.Capability || row.Args != args {
		return workOutcome{State: workRefused, Reason: "请求编号已用于另一项操作"}, nil
	}
	started := row.State == workStored
	out, err := s.workResult(ctx, row)
	if err == nil && started {
		s.bridge.audit.record("remote_work", "", out.State, "「"+from.Name+"」请求 "+row.Capability)
	}
	return out, err
}

// workResult starts a stored request, or reads what became of it.
func (s *Server) workResult(ctx context.Context, row store.RemoteWork) (workOutcome, error) {
	s.work.mu.Lock()
	defer s.work.mu.Unlock()
	row, err := s.St.RemoteWorkByID(ctx, false, row.Device, row.ID)
	if err != nil {
		return workOutcome{}, err
	}
	if slices.Contains(workFinal, row.State) {
		return workOutcome{State: row.State, Reason: row.Reason}, nil
	}
	var out workOutcome
	switch {
	case row.State == workStored && time.Now().UnixMilli() >= row.ExpiresAt:
		out = workOutcome{State: workExpired} // Stored, and then this device stopped.
	case row.Capability == "download.start":
		var in struct {
			Lecture string `json:"lecture_id"`
			Kind    string `json:"kind"`
		}
		if err = json.Unmarshal([]byte(row.Args), &in); err == nil {
			out, err = s.downloadForDevice(ctx, in.Lecture, in.Kind, row.State == workStored)
		}
	default:
		out = workOutcome{State: workRefused, Reason: "这项操作不能交给其他设备"}
	}
	if err != nil {
		return workOutcome{}, err
	}
	_, err = s.St.MoveRemoteWork(ctx, row, out.State, out.Reason, out.Progress)
	return out, err
}

// downloadForDevice queues the job that the download button of this device
// queues, so this device's own settings and sign-ins decide how it runs.
func (s *Server) downloadForDevice(ctx context.Context, lecture, kind string, start bool) (workOutcome, error) {
	lec, err := s.St.Lecture(ctx, lecture)
	if errors.Is(err, sql.ErrNoRows) {
		return workOutcome{State: workRefused, Reason: "那台设备上还没有这节课，请等它同步完成后再试"}, nil
	}
	if err != nil {
		return workOutcome{}, err
	}
	here := slices.Contains(lec.Assets, kind)
	list, err := s.Jobs.List(ctx)
	if err != nil {
		return workOutcome{}, err
	}
	find := func(j store.Job) bool { return j.LectureID == lecture && j.Kind == kind }
	i := slices.IndexFunc(list, find)
	if start && (i < 0 || list[i].State != "running" && list[i].State != "queued") {
		if here {
			return workOutcome{State: workDone}, nil
		}
		if list, err = s.Jobs.Enqueue(ctx, lecture, []string{kind}); err != nil {
			return workOutcome{State: workFailed, Reason: err.Error()}, nil
		}
		i = slices.IndexFunc(list, find)
	}
	state := "canceled"
	if i >= 0 {
		state = list[i].State
	}
	switch {
	case state == "running" || state == "queued":
		return workOutcome{State: workAccepted, Progress: list[i].Progress}, nil
	case here:
		return workOutcome{State: workDone}, nil
	case state == "paused":
		return workOutcome{State: workAccepted, Reason: "已在那台设备上暂停", Progress: list[i].Progress}, nil
	case state == "failed":
		return workOutcome{State: workFailed, Reason: list[i].Error}, nil
	case state == "done":
		return workOutcome{State: workFailed, Reason: "文件已在那台设备上删除"}, nil
	}
	return workOutcome{State: workFailed, Reason: "已在那台设备上取消"}, nil
}

// workItem is a request of this device, for its learner.
type workItem struct {
	ID      string `json:"id"`
	Device  string `json:"device_id"`
	Name    string `json:"device_name"`
	Lecture string `json:"lecture_id"`
	Title   string `json:"title"`
	Kind    string `json:"kind"`
	// State is waiting, unknown, accepted, arriving, done, refused, failed or
	// expired.
	State    string  `json:"state"`
	Reason   string  `json:"reason"`
	Progress float64 `json:"progress"`
	Expires  int64   `json:"expires_at"`
}

type workList struct {
	Work []workItem `json:"work"`
}

func (s *Server) workElsewhere(ctx context.Context, n *devicelink.Node) (workList, error) {
	out := workList{Work: []workItem{}}
	rows, err := s.St.RemoteWorks(ctx, true)
	if err != nil {
		return out, err
	}
	names, titles := map[string]string{}, map[string]string{}
	for _, d := range n.Devices().Paired {
		names[d.ID] = d.Name
	}
	for _, row := range rows {
		item := workItem{ID: row.ID, Device: row.Device, Name: names[row.Device], State: row.State, Reason: row.Reason, Progress: row.Progress, Expires: row.ExpiresAt}
		item.Lecture, item.Kind = workTarget(row)
		title, ok := titles[item.Lecture]
		if !ok {
			lec, err := s.St.Lecture(ctx, item.Lecture)
			if err != nil && !errors.Is(err, sql.ErrNoRows) {
				return out, err
			}
			title = lec.Title
			titles[item.Lecture] = title
		}
		item.Title = title
		out.Work = append(out.Work, item)
	}
	return out, nil
}

func workTarget(row store.RemoteWork) (lecture, kind string) {
	var in struct {
		Lecture string `json:"lecture_id"`
		Kind    string `json:"kind"`
	}
	_ = json.Unmarshal([]byte(row.Args), &in) // Checked before it was stored.
	return in.Lecture, in.Kind
}

// askForWork stores requests for another device. They are sent when it is in
// reach.
func (s *Server) askForWork(n *devicelink.Node, r *http.Request) (any, error) {
	var in struct {
		Device     string            `json:"device_id"`
		Capability string            `json:"capability"`
		Args       []json.RawMessage `json:"args"`
	}
	if err := decode(r, &in); err != nil {
		return nil, err
	}
	d, ok := pairedDevice(n, in.Device)
	switch {
	case !ok:
		return nil, devicelink.ErrUnknown
	case !d.Offers.Run || len(d.Addresses) == 0 && d.Relay == "":
		return nil, badRequest("那台设备没有允许在这里交给它任务")
	case len(in.Args) == 0:
		return nil, badRequest("请求内容无效")
	}
	open, err := s.St.RemoteWorks(r.Context(), true, workFollowed...)
	if err != nil {
		return nil, err
	}
	now := time.Now()
	var add []store.RemoteWork
	for _, raw := range in.Args {
		args, why := remoteArgs(in.Capability, raw)
		if why != "" {
			return nil, badRequest(why)
		}
		same := func(w store.RemoteWork) bool {
			return w.Device == in.Device && w.Capability == in.Capability && w.Args == args
		}
		if !slices.ContainsFunc(open, same) && !slices.ContainsFunc(add, same) { // Asked already.
			add = append(add, store.RemoteWork{Mine: true, Device: in.Device, ID: rand.Text(), Capability: in.Capability, Args: args,
				State: workWaiting, Created: now.UnixMilli(), ExpiresAt: now.Add(workLife).UnixMilli()})
		}
	}
	if len(open)+len(add) > workOpen {
		return nil, badRequest("等待其他设备处理的任务过多，请先完成或取消一部分")
	}
	for _, w := range add {
		if err := s.St.AddRemoteWork(r.Context(), w, workFinal, now.Add(-workKept).UnixMilli()); err != nil {
			return nil, err
		}
	}
	n.Wake()
	s.work.poke()
	s.Bus.Publish("device_work", nil)
	return s.workElsewhere(r.Context(), n)
}

// forgetWork cancels a request that was not sent yet. One that was sent keeps
// running there and is only removed from the list.
func (s *Server) forgetWork(n *devicelink.Node, r *http.Request) (any, error) {
	if err := s.St.ForgetRemoteWork(r.Context(), r.PathValue("id"), workFinal); err != nil {
		return nil, err
	}
	s.Bus.Publish("device_work", nil)
	return s.workElsewhere(r.Context(), n)
}

func pairedDevice(n *devicelink.Node, id string) (devicelink.LinkedDevice, bool) {
	list := n.Devices().Paired
	i := slices.IndexFunc(list, func(d devicelink.LinkedDevice) bool { return d.ID == id })
	if i < 0 {
		return devicelink.LinkedDevice{}, false
	}
	return list[i], true
}

// FollowWork sends this device's requests and reads what became of them.
func (s *Server) FollowWork(ctx context.Context, n *devicelink.Node) {
	for {
		rows, err := s.St.RemoteWorks(ctx, true, workFollowed...)
		byDevice := map[string][]store.RemoteWork{}
		for _, row := range rows {
			byDevice[row.Device] = append(byDevice[row.Device], row)
		}
		var calls sync.WaitGroup
		for device, rows := range byDevice {
			calls.Go(func() { s.followWork(ctx, n, device, rows) })
		}
		calls.Wait()
		var again <-chan time.Time
		if err != nil || len(rows) > 0 {
			again = time.After(workPoll)
		}
		select {
		case <-ctx.Done():
			return
		case <-s.work.woken():
		case <-again:
		}
	}
}

func (s *Server) followWork(ctx context.Context, n *devicelink.Node, device string, rows []store.RemoteWork) {
	// move reports whether the learner had not removed the request meanwhile.
	move := func(row *store.RemoteWork, out workOutcome) bool {
		if row.State == out.State && row.Reason == out.Reason && row.Progress == out.Progress {
			return true
		}
		ok, err := s.St.MoveRemoteWork(ctx, *row, out.State, out.Reason, out.Progress)
		if !ok || err != nil {
			return false
		}
		row.State, row.Reason, row.Progress = out.State, out.Reason, out.Progress
		s.Bus.Publish("device_work", nil)
		return true
	}
	settle := func(row *store.RemoteWork, out workOutcome) {
		switch out.State {
		case workDone:
			if lecture, kind := workTarget(*row); s.hasAsset(ctx, lecture, kind) {
				move(row, workOutcome{State: workDone})
			} else if row.State != workArriving && move(row, workOutcome{State: workArriving}) && s.Data != nil {
				s.Data.Soon(ctx)
			}
		case workStored, workAccepted:
			move(row, workOutcome{workAccepted, out.Reason, out.Progress})
		case workRefused, workFailed, workExpired:
			move(row, workOutcome{State: out.State, Reason: out.Reason})
		}
	}
	d, paired := pairedDevice(n, device)
	var asked []*store.RemoteWork
	for i := range rows {
		row := &rows[i]
		switch {
		case row.State == workArriving:
			settle(row, workOutcome{State: workDone})
		case !paired || d.State == "removed":
			move(row, workOutcome{State: workFailed, Reason: "已不再与那台设备配对"})
		case row.State == workWaiting && time.Now().UnixMilli() >= row.ExpiresAt:
			move(row, workOutcome{State: workExpired})
		case row.State != workWaiting && d.State == "online":
			asked = append(asked, row)
		}
	}
	if !paired || d.State != "online" {
		return
	}
	batches := slices.Collect(slices.Chunk(asked, workBatch))
	if len(batches) == 0 {
		// Reading first shows that the connection still works, so that a request
		// is not sent into a dead one and left without an answer.
		batches = [][]*store.RemoteWork{nil}
	}
	for _, batch := range batches {
		query := url.Values{}
		for _, row := range batch {
			query.Add("id", row.ID)
		}
		var known map[string]workOutcome
		if status, err := s.callWork(ctx, n, device, http.MethodGet, workPath+"?"+query.Encode(), nil, &known); err != nil || status != http.StatusOK {
			return
		}
		for _, row := range batch {
			if out, ok := known[row.ID]; ok {
				settle(row, out)
			} else if row.State == workUnknown {
				move(row, workOutcome{State: workWaiting}) // It never arrived.
			} else {
				move(row, workOutcome{State: workFailed, Reason: "那台设备没有这项请求的记录"})
			}
		}
	}
	for i := range rows {
		row := &rows[i]
		left := row.ExpiresAt - time.Now().UnixMilli()
		// Recorded first: after a crash or a lost answer the ID is read, not sent again.
		if row.State != workWaiting || left <= 0 || !move(row, workOutcome{State: workUnknown}) {
			continue
		}
		var out workOutcome
		status, err := s.callWork(ctx, n, device, http.MethodPost, workPath, workRequest{row.ID, row.Capability, json.RawMessage(row.Args), left}, &out)
		switch {
		case errors.Is(err, devicelink.ErrUnreachable): // Nothing was sent.
			move(row, workOutcome{State: workWaiting})
			return
		case err != nil:
			return
		case status == http.StatusForbidden:
			move(row, workOutcome{State: workRefused, Reason: "那台设备不再允许在这里交给它任务"})
		case status == http.StatusNotFound || status == http.StatusBadRequest:
			move(row, workOutcome{State: workRefused, Reason: "那台设备的 Coursive 版本不支持这项操作"})
		case status == http.StatusOK:
			settle(row, out)
		}
	}
}

func (s *Server) callWork(ctx context.Context, n *devicelink.Node, device, method, path string, in, out any) (int, error) {
	ctx, cancel := context.WithTimeout(ctx, 20*time.Second)
	defer cancel()
	return n.Call(ctx, device, method, path, in, out)
}

func (s *Server) hasAsset(ctx context.Context, lecture, kind string) bool {
	lec, err := s.St.Lecture(ctx, lecture)
	return err == nil && slices.Contains(lec.Assets, kind)
}
