package server

import (
	"bytes"
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"slices"
	"strings"
	"sync"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/library"
)

type deskGrant struct {
	External, Direct                     bool
	EvidenceTask                         string
	Kind, ID, Task, Image, View, Session string
	IssuedAt, Expires                    time.Time
}
type deskSessions struct {
	mu    sync.RWMutex
	keys  map[[32]byte]deskGrant
	focus deskFocus
}

func deskCtx(ctx context.Context, kind, id string) (context.Context, error) {
	switch kind {
	case "lecture":
		return ctx, nil
	case "notebook":
		return library.WithNotebook(ctx, id), nil
	}
	return ctx, badRequest("无效的画布类型")
}
func deskBody(w http.ResponseWriter, r *http.Request, out any) error {
	dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, 512<<10))
	dec.DisallowUnknownFields()
	if err := dec.Decode(out); err != nil {
		return badRequest("画布请求格式错误")
	}
	if err := dec.Decode(new(any)); !errors.Is(err, io.EOF) {
		return badRequest("画布请求应只有一个对象")
	}
	return nil
}
func (s *Server) openDeskSession(w http.ResponseWriter, r *http.Request) (any, error) {
	var init struct {
		Image string `json:"image,omitempty"`
	}
	if err := deskBody(w, r, &init); err != nil {
		return nil, err
	}
	id, kind := r.PathValue("id"), r.PathValue("kind")
	ctx, e := deskCtx(r.Context(), kind, id)
	if e != nil {
		return nil, e
	}
	if _, e = s.Lib.StudyCanvas(ctx, id); e != nil {
		return nil, studyError(e)
	}
	if init.Image != "" {
		if _, _, e = s.Lib.StudyAttachment(ctx, id, init.Image); e != nil {
			return nil, studyError(e)
		}
	}
	s.desk.mu.Lock()
	defer s.desk.mu.Unlock()
	return s.issueDeskGrant(w, deskGrant{Kind: kind, ID: id, Image: init.Image})
}

// issueDeskGrant is called with desk.mu held by both application and external clients.
func (s *Server) issueDeskGrant(w http.ResponseWriter, g deskGrant) (any, error) {
	if s.desk.keys == nil {
		s.desk.keys = make(map[[32]byte]deskGrant)
	}
	now := time.Now()
	for k, g := range s.desk.keys {
		if !now.Before(g.Expires) {
			delete(s.desk.keys, k)
		}
	}
	if len(s.desk.keys) >= 128 {
		return nil, apiError{429, "当前画布会话过多"}
	}
	raw := make([]byte, 16)
	if _, err := rand.Read(raw); err != nil {
		return nil, err
	}
	key := rand.Text()
	g.Task = hex.EncodeToString(raw)
	g.IssuedAt = now
	g.Expires = now.Add(canvasIdle)
	s.desk.keys[sha256.Sum256([]byte(key))] = g
	if w != nil {
		w.Header().Set("Cache-Control", "no-store")
	}
	return map[string]any{"task": g.Task, "key": key, "expires_at": g.Expires.Unix()}, nil
}
func (s *Server) closeDeskSession(_ http.ResponseWriter, r *http.Request) (any, error) {
	s.desk.mu.Lock()
	defer s.desk.mu.Unlock()
	for k, g := range s.desk.keys {
		if g.Kind == r.PathValue("kind") && g.ID == r.PathValue("id") && g.Task == r.PathValue("task") {
			delete(s.desk.keys, k)
		}
	}
	return map[string]bool{"closed": true}, nil
}
func (s *Server) deskDraftList(_ http.ResponseWriter, r *http.Request) (any, error) {
	id := r.PathValue("id")
	ctx, e := deskCtx(r.Context(), r.PathValue("kind"), id)
	if e != nil {
		return nil, e
	}
	list, e := s.Lib.DeskDrafts(ctx, id)
	return list, studyError(e)
}
func (s *Server) deskDecision(_ http.ResponseWriter, r *http.Request) (any, error) {
	id, kind := r.PathValue("id"), r.PathValue("kind")
	ctx, e := deskCtx(r.Context(), kind, id)
	if e != nil {
		return nil, e
	}
	s.bridge.mu.Lock()
	defer s.bridge.mu.Unlock()
	state, e := s.decideDesk(ctx, kind, id, r.PathValue("task"), r.PathValue("action"))
	if e == nil && state.State == "accepted" && s.bridge.trustPath != "" {
		canvas := canvasForDesk(kind, id)
		rows, _, err := s.receiptsMatching(func(r deskReceipt) bool {
			return r.Name == "propose" && r.Canvas == canvas && r.PendingTask == state.ID && r.Result == nil
		})
		if err != nil {
			return nil, err
		}
		for _, r := range rows {
			r.Result = map[string]any{"state": "accepted", "task": state.ID, "receipt_id": r.ID}
			if err = s.saveReceipt(r); err != nil {
				return nil, err
			}
			s.receiptEvent(r)
		}
	}
	if e == nil && state.ExternalChange {
		s.bridge.audit.record("propose", focusCanvas(deskFocus{kind: kind, id: id}), state.State, "")
	}
	if e == nil && s.Bus != nil {
		s.Bus.Publish("desk_changed", map[string]any{"kind": kind, "id": id, "task": state.ID, "state": state.State})
	}
	return struct {
		library.DeskDecision
		HistoryAt int64 `json:"history_at"`
	}{state, time.Now().UnixMicro()}, studyError(e)
}
func (s *Server) decideDesk(ctx context.Context, kind, id, task, action string) (library.DeskDecision, error) {
	files := make(map[string]*os.File)
	defer func() {
		for _, f := range files {
			f.Close()
			os.Remove(f.Name())
		}
	}()
	return s.Lib.DecideVerifiedDeskDraft(ctx, id, task, action, func(d *library.DeskDraft) error { return s.prepareDeskAcceptance(ctx, kind, id, d, files) }, files)
}
func (s *Server) deskTool(w http.ResponseWriter, r *http.Request) {
	key := appBearer(r)
	s.bridge.mu.Lock()
	s.refreshDeskPolicy()
	_, paired := s.bridge.grants[key]
	tool := r.PathValue("tool")
	if tool == "read_canvas_region" && (!paired || s.bridge.trust.Mode == "ask") {
		s.bridge.mu.Unlock()
		writeErr(w, apiError{403, "请先授权画布画面检视"})
		return
	}
	direct := paired && (tool == "read_canvas_region" || (s.bridge.trust.Mode == "full" && tool == "propose"))
	s.bridge.mu.Unlock()
	if direct {
		s.appTool(w, r)
		return
	}
	result, g, err := s.authorizedDeskTool(w, r, key)
	if err != nil {
		writeErr(w, studyError(err))
		return
	}
	if g.Session != "" {
		s.bridge.mu.Lock()
		renewed := s.renewWorkspace(w, key)
		s.bridge.mu.Unlock()
		if !renewed {
			w.Header().Set("X-Coursive-Lease-Status", "expired")
		}
	}
	w.Header().Set("Cache-Control", "no-store")
	writeJSON(w, 200, result)
}

// Hold the foreground read lock during view-scoped tools, then release it
// before acquiring bridge.mu for renewal (bridge.mu always precedes desk.mu).
func (s *Server) authorizedDeskTool(w http.ResponseWriter, r *http.Request, key [32]byte) (any, deskGrant, error) {
	s.desk.mu.RLock()
	g, valid := s.desk.keys[key]
	if g.View != "" {
		defer s.desk.mu.RUnlock()
		valid = valid && s.desk.focus.epoch == g.View && time.Now().Before(s.desk.focus.until)
	} else {
		s.desk.mu.RUnlock()
	}
	if !valid || !time.Now().Before(g.Expires) {
		return nil, g, apiError{401, "画布授权已结束"}
	}
	ctx, err := deskCtx(r.Context(), g.Kind, g.ID)
	if err != nil {
		return nil, g, err
	}
	result, err := s.runDeskTool(w, r, ctx, g)
	return result, g, err
}
func (s *Server) runDeskTool(w http.ResponseWriter, r *http.Request, ctx context.Context, g deskGrant) (any, error) {
	switch r.PathValue("tool") {
	case "read_canvas_region":
		return s.readDeskRegion(w, r, ctx, g)
	case "list_annotations":
		var q struct{}
		if e := deskBody(w, r, &q); e != nil {
			return nil, e
		}
		doc, e := s.Lib.StudyCanvas(ctx, g.ID)
		if e != nil {
			return nil, e
		}
		return map[string]any{"annotations": deskAnnotations(doc), "base": doc.BaseHash}, nil
	case "canvas_map", "get_canvas":
		var q struct {
			Offset int `json:"offset"`
		}
		if e := deskBody(w, r, &q); e != nil {
			return nil, e
		}
		if q.Offset < 0 || q.Offset > 2000 {
			return nil, library.ErrStudyInvalid
		}
		d, e := s.Lib.StudyCanvas(ctx, g.ID)
		if e != nil {
			return nil, e
		}
		layers := map[string]bool{}
		for _, l := range d.Layers {
			layers[l.ID] = l.Visible
		}
		cards := []map[string]any{}
		visible := map[string]bool{}
		page := map[string]bool{}
		n := 0
		attached := map[string]bool{}
		for _, v := range d.Strokes {
			if v.Anchor != "" {
				attached[v.Anchor] = true
			}
		}
		for _, c := range d.Objects {
			if !layers[c.Layer] {
				continue
			}
			visible[c.ID] = true
			n++
			if n <= q.Offset || len(cards) >= 80 {
				continue
			}
			title := c.HeaderTitle
			if title == "" {
				title = c.Title
			}
			excerpt := []rune(strings.TrimSpace(c.Text))
			if len(excerpt) > 100 {
				excerpt = excerpt[:100]
			}
			page[c.ID] = true
			cards = append(cards, map[string]any{"id": c.ID, "type": c.Type, "layer": c.Layer, "title": title, "summary": string(excerpt), "x": c.X, "y": c.Y, "w": c.W, "h": c.H, "rotation": c.Rotation, "anchored_ink": attached[c.ID], "locked": c.PositionLocked})
		}
		edges := []library.StudyConnection{}
		for _, edge := range d.Connections {
			if visible[edge.From] && visible[edge.To] && (page[edge.From] || page[edge.To]) {
				edges = append(edges, edge)
			}
		}
		return map[string]any{"canvas_id": canvasForDesk(g.Kind, g.ID), "ink_bounds": deskInkBounds(d), "base": d.BaseHash, "revision": d.Revision, "layers": slices.DeleteFunc(slices.Clone(d.Layers), func(l library.StudyLayer) bool { return !l.Visible }), "cards": cards, "connections": edges, "total": n, "selection_image": g.Image != ""}, nil
	case "source_slice", "locate":
		var q struct {
			Card     string    `json:"card"`
			Revision int64     `json:"revision"`
			Start    int       `json:"start"`
			End      int       `json:"end"`
			Page     int       `json:"page"`
			FromMs   int64     `json:"from_ms"`
			ToMs     int64     `json:"to_ms"`
			Region   []float64 `json:"region"`
			Image    bool      `json:"image"`
		}
		if e := deskBody(w, r, &q); e != nil {
			return nil, e
		}
		if q.Image {
			if g.Image == "" || r.PathValue("tool") != "source_slice" {
				return nil, apiError{403, "没有授权选区图像"}
			}
			a, b, e := s.Lib.StudyAttachment(ctx, g.ID, g.Image)
			if e != nil {
				return nil, e
			}
			return map[string]any{"mimeType": a.MimeType, "data": b}, nil
		}
		if q.Card == "" || q.Start < 0 || q.End < q.Start || q.Page < 0 || q.FromMs < 0 || q.ToMs < q.FromMs || q.ToMs-q.FromMs > 180000 {
			return nil, library.ErrStudyInvalid
		}
		query := library.StudyContextRequest{Revision: q.Revision, Objects: []string{q.Card}, Selection: library.StudySelection{ObjectID: q.Card, Start: q.Start, End: q.End, Region: q.Region}}
		if q.Page > 0 {
			query.ObjectPages = map[string]int{q.Card: q.Page}
		}
		if q.ToMs > q.FromMs {
			query.VideoRanges = map[string][]int64{q.Card: {q.FromMs, q.ToMs}}
			if q.Card == "lecture" && g.Kind == "lecture" {
				query.IncludeVideo = true
				query.FromMs, query.ToMs = q.FromMs, q.ToMs
			}
		}
		data, e := s.Lib.StudyContext(ctx, g.ID, query)
		if e != nil {
			return nil, e
		}
		if len(data.Sources) == 0 {
			return nil, library.ErrStudyInvalid
		}
		src := data.Sources[len(data.Sources)-1]
		if r.PathValue("tool") == "locate" {
			if s.Bus != nil {
				s.Bus.Publish("desk_locate", map[string]any{"kind": g.Kind, "id": g.ID, "anchor": src.Anchor})
			}
			return map[string]any{"anchor": src.Anchor, "requested": true}, nil
		}
		if s.Bus != nil {
			origin := library.DeskDraftBuiltIn
			if g.External || g.View != "" {
				origin = library.DeskDraftExternal
			}
			// The open canvas lights the card while the assistant reads it.
			s.Bus.Publish("desk_reading", map[string]any{"kind": g.Kind, "id": g.ID, "task": g.Task, "card": q.Card, "origin": origin})
		}
		src.ImagePath = ""
		if r.PathValue("tool") == "source_slice" && src.Text != "" && src.Anchor.Fingerprint != "" {
			canvas := "lec:" + g.ID
			if g.Kind == "notebook" {
				canvas = "nb:" + g.ID
			}
			token, e := s.bridge.proofs.issue(g.Session, g.Task, g.Expires, evidenceRead{Tool: "source_slice", Canvas: canvas, Selection: &query, Version: digest([]byte(src.Text)), Anchor: src.Anchor})
			if e != nil {
				return nil, e
			}
			return struct {
				library.StudyContextSource
				SourceToken string `json:"source_token"`
			}{src, token}, nil
		}
		return src, nil
	case "propose":
		draft, err := s.stageDeskDraft(w, r, ctx, g)
		if err == nil && s.Data != nil {
			s.Data.Soon(s.Ctx)
		}
		return draft, err
	default:
		return nil, apiError{404, "未知的画布工具"}
	}
}

// submitDeskDraft uses the same review queue as a live desk session. The task
// identifier makes a retried submission idempotent within its canvas.
func (s *Server) submitDeskDraft(w http.ResponseWriter, r *http.Request) (any, error) {
	g := deskGrant{Kind: r.PathValue("kind"), ID: r.PathValue("id"), Task: r.PathValue("task")}
	ctx, err := deskCtx(r.Context(), g.Kind, g.ID)
	if err != nil {
		return nil, err
	}
	draft, err := s.stageDeskDraft(w, r, ctx, g)
	return draft, studyError(err)
}

// Stored drafts include host-generated material and geometry. Only the request
// decoder rejects these fields; loading a historical draft must preserve them.
type deskInputOperations []library.DeskOperation

func (ops *deskInputOperations) UnmarshalJSON(data []byte) error {
	var rows []map[string]json.RawMessage
	if err := json.Unmarshal(data, &rows); err != nil {
		return err
	}
	for _, row := range rows {
		for key := range row {
			switch strings.ToLower(key) {
			case "fields", "initial_width", "initial_height", "verified", "material_sha256", "materialized":
				return library.ErrStudyInvalid
			}
		}
	}
	dec := json.NewDecoder(bytes.NewReader(data))
	dec.DisallowUnknownFields()
	if err := dec.Decode((*[]library.DeskOperation)(ops)); err != nil {
		return err
	}
	for i, op := range *ops {
		if op.Op != "update" && op.Op != "remove" && op.Op != "disconnect" {
			continue
		}
		for k, v := range rows[i] {
			if k == "op" || k == "id" {
				continue
			}
			if op.Op != "update" || !slices.Contains([]string{"title", "text", "format", "x", "y", "width", "height", "layer", "sources"}, k) || string(v) == "null" {
				return library.ErrStudyInvalid
			}
			(*ops)[i].Fields = append((*ops)[i].Fields, k)
		}
		slices.Sort((*ops)[i].Fields)
	}
	return nil
}

func (s *Server) stageDeskDraft(w http.ResponseWriter, r *http.Request, ctx context.Context, g deskGrant) (any, error) {
	var q struct {
		StageOnly  bool                `json:"stage_only"`
		RequestID  string              `json:"request_id"`
		TaskID     string              `json:"task_id"`
		Title      string              `json:"title"`
		Base       string              `json:"base"`
		Operations deskInputOperations `json:"operations"`
	}
	if e := deskBody(w, r, &q); e != nil {
		return nil, e
	}
	if g.External {
		g.EvidenceTask = g.Task
		if len(q.RequestID) > 128 || len(q.TaskID) > 128 {
			return nil, library.ErrStudyLimit
		}
		if q.RequestID == "" {
			g.Task = digest([]byte(library.NewID()))[:32]
		} else {
			g.Task = digest([]byte(canvasForDesk(g.Kind, g.ID) + "|propose|" + q.RequestID))[:32]
		}
	}
	if e := s.describeRichOperations(ctx, g, q.Operations); e != nil {
		return nil, e
	}
	origin := library.DeskDraftBuiltIn
	if g.External || g.View != "" {
		origin = library.DeskDraftExternal
	}
	draft, e := s.Lib.StageDeskDraft(ctx, g.ID, g.Task, library.DeskDraft{
		Title: q.Title, Base: q.Base, Operations: q.Operations, Origin: origin,
	})
	if e != nil {
		return nil, e
	}
	out := map[string]any{"task": g.Task}
	if g.Direct && !q.StageOnly {
		result, err := s.decideDesk(ctx, g.Kind, g.ID, g.Task, "accepted")
		if err != nil {
			_, _ = s.decideDesk(ctx, g.Kind, g.ID, g.Task, "discarded")
			return nil, err
		}
		draft.Decision = result
		doc, err := s.Lib.StudyCanvas(ctx, g.ID)
		if err != nil {
			return nil, err
		}
		ids := []string{}
		for _, op := range q.Operations {
			ids = append(ids, op.ID)
		}
		out["base"], out["object_ids"], out["receipt_id"] = doc.BaseHash, ids, g.Task
	}
	if e == nil && g.Session != "" {
		s.bridge.audit.record("propose", focusCanvas(deskFocus{kind: g.Kind, id: g.ID}), draft.Decision.State, fmt.Sprintf("%d 项卡片或连线操作", len(q.Operations)))
	}
	if e == nil && s.Bus != nil {
		s.Bus.Publish("desk_changed", map[string]any{"kind": g.Kind, "id": g.ID, "task": g.Task, "state": draft.Decision.State})
	}
	out["state"] = draft.Decision.State
	return out, e
}
