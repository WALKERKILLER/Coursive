package library

import (
	"cmp"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path"
	"reflect"
	"slices"
	"strings"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/canvasfiles"
	"github.com/walkerkiller/coursive/daemon/internal/filecommit"
)

type DeskDecision struct {
	ExternalChange bool     `json:"-"`
	ID             string   `json:"id"`
	State          string   `json:"state"`
	Retained       []string `json:"retained,omitempty"`
	// At is when the state was last decided, in Unix seconds.
	At int64 `json:"at,omitempty"`
}
type DeskPoint struct {
	X float64 `json:"x"`
	Y float64 `json:"y"`
}
type DeskOperation struct {
	Format          string   `json:"format,omitempty"`
	Path            string   `json:"path,omitempty"`
	LectureID       string   `json:"lecture_id,omitempty"`
	SourceTokens    []string `json:"sources,omitempty"`
	RequestedWidth  *float64 `json:"width,omitempty"`
	RequestedHeight *float64 `json:"height,omitempty"`
	// These fields are set only by the host and are rejected on the wire.
	Verified     []DeskSource `json:"verified,omitempty"`
	MaterialSHA  string       `json:"material_sha256,omitempty"`
	Materialized *StudyObject `json:"materialized,omitempty"`
	Width        float64      `json:"initial_width,omitempty"`
	Height       float64      `json:"initial_height,omitempty"`
	Op           string       `json:"op"`
	ID           string       `json:"id"`
	X            *float64     `json:"x,omitempty"`
	Y            *float64     `json:"y,omitempty"`
	Layer        string       `json:"layer,omitempty"`
	Title        string       `json:"title,omitempty"`
	Text         string       `json:"text,omitempty"`
	From         string       `json:"from,omitempty"`
	To           string       `json:"to,omitempty"`
	FromEdge     string       `json:"from_edge,omitempty"`
	ToEdge       string       `json:"to_edge,omitempty"`
}
type DeskSource struct {
	Anchor StudyAnchor     `json:"anchor"`
	Read   json.RawMessage `json:"read"`
}

type DeskDraftOrigin string

const (
	DeskDraftBuiltIn  DeskDraftOrigin = "built_in"
	DeskDraftExternal DeskDraftOrigin = "external"
)

type DeskDraft struct {
	Materialization int                  `json:"materialization,omitempty"`
	SchemaVersion   int                  `json:"schemaVersion,omitempty"`
	Origin          DeskDraftOrigin      `json:"origin,omitempty"`
	ID              string               `json:"id"`
	Title           string               `json:"title"`
	Base            string               `json:"base"`
	Operations      []DeskOperation      `json:"operations"`
	Before          map[string]DeskPoint `json:"before,omitempty"`
	Decision        DeskDecision         `json:"decision,omitzero"`
}

func deskStatus(d StudyDocument, id string) DeskDecision {
	for _, state := range d.DeskDecisions {
		if state.ID == id {
			return state
		}
	}
	return DeskDecision{ID: id, State: "pending"}
}
func readDeskDraft(r *os.Root, dir, task string) (DeskDraft, error) {
	var draft DeskDraft
	if !notebookID.MatchString(task) {
		return draft, ErrStudyInvalid
	}
	f, e := r.Open(dir + "/study-drafts/" + task + ".json")
	if e != nil {
		return draft, e
	}
	defer f.Close()
	b, e := io.ReadAll(io.LimitReader(f, 512<<10+1))
	if e != nil {
		return draft, e
	}
	if len(b) > 512<<10 || json.Unmarshal(b, &draft) != nil || draft.ID != task || len(draft.Operations) == 0 || len(draft.Operations) > 80 {
		return draft, ErrStudyInvalid
	}
	return draft, nil
}
func (l *Library) DeskDrafts(ctx context.Context, id string) ([]DeskDraft, error) {
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
	r, dir, e := l.studyRoot(ctx, id)
	if e != nil {
		return nil, e
	}
	defer r.Close()
	d, e := readStudy(r, dir)
	if e != nil {
		return nil, e
	}
	ret := []DeskDraft{}
	f, e := r.Open(dir + "/study-drafts")
	if errors.Is(e, os.ErrNotExist) {
		return ret, nil
	}
	if e != nil {
		return nil, e
	}
	defer f.Close()
	entries, e := f.ReadDir(-1)
	if e != nil {
		return nil, e
	}
	for _, v := range entries {
		task, ok := strings.CutSuffix(v.Name(), ".json")
		if !ok || !notebookID.MatchString(task) {
			continue
		}
		draft, e := readDeskDraft(r, dir, task)
		if e != nil {
			return nil, e
		}
		draft.Decision = deskStatus(d, task)
		if draft.Decision.State != "discarded" {
			ret = append(ret, draft)
		}
	}
	// Pending drafts first, then the decided ones from the latest.
	slices.SortFunc(ret, func(a, b DeskDraft) int {
		pa, pb := a.Decision.State == "pending", b.Decision.State == "pending"
		switch {
		case pa != pb:
			if pa {
				return -1
			}
			return 1
		case a.Decision.At != b.Decision.At:
			return cmp.Compare(b.Decision.At, a.Decision.At)
		}
		return strings.Compare(a.ID, b.ID)
	})
	return ret, nil
}
func deskCard(d *StudyDocument, id string) *StudyObject {
	for i := range d.Objects {
		if d.Objects[i].ID == id {
			return &d.Objects[i]
		}
	}
	return nil
}
func deskEditable(d *StudyDocument, layer string) bool {
	return slices.ContainsFunc(d.Layers, func(v StudyLayer) bool { return v.ID == layer && v.Visible && !v.Locked })
}
func deskAnchoredInk(d *StudyDocument, id string) bool {
	return slices.ContainsFunc(d.Strokes, func(s StudyStroke) bool { return s.Anchor == id })
}
func deskEdge(op DeskOperation) StudyConnection {
	return StudyConnection{ID: op.ID, From: op.From, To: op.To, FromEdge: op.FromEdge, ToEdge: op.ToEdge}
}
func deskNote(op DeskOperation) StudyObject {
	var c StudyObject
	if op.Materialized != nil {
		c = *op.Materialized
	} else {
		c = StudyObject{Type: "text", Title: op.Title, Text: op.Text, Format: op.Format, W: 360, H: 180}
	}
	c.ID, c.Layer, c.X, c.Y = op.ID, op.Layer, *op.X, *op.Y
	if op.Width > 0 && op.Height > 0 {
		c.W, c.H = op.Width, op.Height
	}
	for _, proof := range op.Verified {
		c.Sources = append(c.Sources, proof.Anchor)
	}
	return c
}
func deskError(msg string) error { return fmt.Errorf("%w：%s", ErrStudyConflict, msg) }

func planDeskChanges(d *StudyDocument, draft *DeskDraft, capture bool) error {
	used := map[string]bool{}
	for _, op := range draft.Operations {
		if !validStudyID(op.ID) || used[op.ID] {
			return ErrStudyInvalid
		}
		used[op.ID] = true
		card := deskCard(d, op.ID)
		switch op.Op {
		case "move", "add", "add_material_card", "add_lecture_card":
			if op.X == nil || op.Y == nil || !finite(*op.X) || !finite(*op.Y) || op.From != "" || op.To != "" || op.FromEdge != "" || op.ToEdge != "" {
				return ErrStudyInvalid
			}
			if op.Op != "move" {
				if card != nil || !deskEditable(d, op.Layer) {
					return deskError("新增卡片标识或图层已改变")
				}
				if strings.TrimSpace(op.Title) == "" || len(op.Title) > 960 || len(op.Text) > 64000 {
					return ErrStudyInvalid
				}
				d.Objects = append(d.Objects, deskNote(op))
				continue
			}
			if op.Layer != "" || op.Title != "" || op.Text != "" {
				return ErrStudyInvalid
			}
			if card == nil || card.PositionLocked || !deskEditable(d, card.Layer) || deskAnchoredInk(d, card.ID) {
				return deskError("卡片已移动、锁定或有随卡手写")
			}
			before := DeskPoint{card.X, card.Y}
			if capture {
				draft.Before[card.ID] = before
			} else if original, ok := draft.Before[card.ID]; !ok || original != before {
				return deskError("卡片位置已改变")
			}
			card.X, card.Y = *op.X, *op.Y
		case "connect":
			if op.X != nil || op.Y != nil || op.Title != "" || op.Text != "" || op.Layer != "" || op.From == op.To {
				return ErrStudyInvalid
			}
			a, b := deskCard(d, op.From), deskCard(d, op.To)
			if a == nil || b == nil || !deskEditable(d, a.Layer) || !deskEditable(d, b.Layer) || card != nil || slices.ContainsFunc(d.Connections, func(c StudyConnection) bool { return c.ID == op.ID }) {
				return deskError("连线端点或标识已改变")
			}
			d.Connections = append(d.Connections, deskEdge(op))
		default:
			return ErrStudyInvalid
		}
	}
	return nil
}
func (l *Library) StageDeskDraft(ctx context.Context, id, task string, proposal DeskDraft) (DeskDraft, error) {
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
	if !notebookID.MatchString(task) || len(proposal.Operations) < 1 || len(proposal.Operations) > 80 || strings.TrimSpace(proposal.Title) == "" || len(proposal.Title) > 960 {
		return DeskDraft{}, ErrStudyInvalid
	}
	r, dir, e := l.studyRoot(ctx, id)
	if e != nil {
		return DeskDraft{}, e
	}
	defer r.Close()
	d, e := readStudy(r, dir)
	if e != nil {
		return DeskDraft{}, e
	}
	old, e := readDeskDraft(r, dir, task)
	if e == nil {
		if err := normalizeDeskOperations(&proposal, old.Materialization); err != nil {
			return old, err
		}
		same := slices.Clone(old.Operations)
		for i := range same {
			same[i].Materialized = nil
		}
		if old.Title != proposal.Title || old.Base != proposal.Base || !reflect.DeepEqual(same, proposal.Operations) {
			return old, deskError("这个任务已提交其他草稿")
		}
		old.Decision = deskStatus(d, task)
		return old, nil
	}
	if !errors.Is(e, os.ErrNotExist) {
		return DeskDraft{}, e
	}
	if d.BaseHash != proposal.Base {
		return DeskDraft{}, deskError("请重新读取画布后提交草稿")
	}
	if err := normalizeDeskOperations(&proposal, 2); err != nil {
		return DeskDraft{}, err
	}
	proposal.ID = task
	proposal.SchemaVersion = canvasfiles.SchemaVersion
	proposal.Before = map[string]DeskPoint{}
	proposal.Decision = DeskDecision{}
	if e = planDeskChanges(&d, &proposal, true); e != nil {
		return DeskDraft{}, e
	}
	if e = validateStudy(d, r, dir, InNotebook(ctx, id)); e != nil {
		return DeskDraft{}, e
	}
	if e = checkedStudyDir(r, dir+"/study-drafts", true); e != nil {
		return DeskDraft{}, e
	}
	b, e := json.Marshal(proposal)
	if e != nil {
		return DeskDraft{}, e
	}
	if len(b) > 512<<10 {
		return DeskDraft{}, ErrStudyLimit
	}
	proposal.Decision = deskStatus(d, task)
	return proposal, filecommit.PrivateBytes(r, dir+"/study-drafts/"+task+".json", b)
}

func undoDeskChanges(d *StudyDocument, draft DeskDraft) ([]string, error) {
	retained := []string{}
	for _, op := range slices.Backward(draft.Operations) {
		keep := false
		card := deskCard(d, op.ID)
		switch op.Op {
		case "connect":
			for i, c := range d.Connections {
				if c.ID == op.ID {
					a, b := deskCard(d, c.From), deskCard(d, c.To)
					if c == deskEdge(op) && a != nil && b != nil && deskEditable(d, a.Layer) && deskEditable(d, b.Layer) {
						d.Connections = slices.Delete(d.Connections, i, i+1)
					} else {
						keep = true
					}
					break
				}
			}
		case "move":
			if card == nil {
				continue
			}
			before, ok := draft.Before[op.ID]
			if !ok || op.X == nil || op.Y == nil {
				return nil, ErrStudyInvalid
			}
			if card.X == *op.X && card.Y == *op.Y && !card.PositionLocked && deskEditable(d, card.Layer) && !deskAnchoredInk(d, card.ID) {
				card.X, card.Y = before.X, before.Y
			} else {
				keep = true
			}
		case "add", "add_material_card", "add_lecture_card":
			if card == nil {
				continue
			}
			if op.X == nil || op.Y == nil {
				return nil, ErrStudyInvalid
			}
			expected := deskNote(op)
			// The reader materializes its default page aspect on a round trip,
			// even for a text card which has no page.
			if card.PageAspect == 0.75 {
				expected.PageAspect = card.PageAspect
			}
			keep = !reflect.DeepEqual(*card, expected) || !deskEditable(d, card.Layer) || deskAnchoredInk(d, op.ID) ||
				slices.ContainsFunc(d.Connections, func(v StudyConnection) bool { return v.From == op.ID || v.To == op.ID }) ||
				slices.ContainsFunc(d.Objects, func(v StudyObject) bool {
					return slices.ContainsFunc(v.Sources, func(a StudyAnchor) bool { return a.ObjectID == op.ID })
				})
			if !keep {
				d.Objects = slices.DeleteFunc(d.Objects, func(c StudyObject) bool { return c.ID == op.ID })
			}
		default:
			return nil, ErrStudyInvalid
		}
		if keep {
			retained = append(retained, op.ID)
		}
	}
	return retained, nil
}
func (l *Library) DecideDeskDraft(ctx context.Context, id, task, action string) (DeskDecision, error) {
	return l.DecideVerifiedDeskDraft(ctx, id, task, action, nil, nil)
}

func (l *Library) DecideVerifiedDeskDraft(ctx context.Context, id, task, action string, verify func(*DeskDraft) error, files map[string]*os.File) (decision DeskDecision, err error) {
	var verified *DeskDraft
	var originalOperations []byte
	if action == "accepted" && verify != nil {
		drafts, err := l.DeskDrafts(ctx, id)
		if err != nil {
			return DeskDecision{}, err
		}
		for i := range drafts {
			candidate := &drafts[i]
			if candidate.ID == task && candidate.Decision.State == "pending" {
				originalOperations, err = json.Marshal(candidate.Operations)
				if err != nil {
					return candidate.Decision, err
				}
				if err = verify(candidate); err != nil {
					return candidate.Decision, err
				}
				verified = candidate
				break
			}
		}
	}
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
	r, dir, e := l.studyRoot(ctx, id)
	if e != nil {
		return DeskDecision{}, e
	}
	defer r.Close()
	draft, e := readDeskDraft(r, dir, task)
	if e != nil {
		return DeskDecision{}, e
	}
	d, e := readStudy(r, dir)
	if e != nil {
		return DeskDecision{}, e
	}
	var created []string
	var oldDraft []byte
	file := dir + "/study-drafts/" + task + ".json"
	defer func() {
		if err == nil {
			return
		}
		if oldDraft != nil {
			err = errors.Join(err, filecommit.PrivateBytes(r, file, oldDraft))
		}
		for _, p := range slices.Backward(created) {
			err = errors.Join(err, r.RemoveAll(p))
		}
	}()
	state := deskStatus(d, task)
	if state.State == action {
		return state, nil
	}
	defer func() { decision.ExternalChange = err == nil && draft.Origin == DeskDraftExternal }()
	switch action {
	case "accepted", "discarded":
		if state.State != "pending" {
			return state, ErrStudyConflict
		}
		if action == "accepted" {
			if richDeskDraft(draft) {
				if verified == nil || draft.Base != d.BaseHash {
					return state, deskError("请重新读取原件及画布后提交")
				}
				current, e := json.Marshal(draft.Operations)
				if e != nil || string(current) != string(originalOperations) {
					return state, ErrStudyConflict
				}
				draft.Operations = verified.Operations
				for i := range draft.Operations {
					op := &draft.Operations[i]
					if op.Op != "add_material_card" {
						continue
					}
					snapshot := files[op.ID]
					if snapshot == nil {
						return state, ErrStudyInvalid
					}
					result, e := l.importStudyAssetAt(ctx, r, dir, path.Base(op.Path), snapshot, true, &created)
					if e != nil {
						return state, e
					}
					if len(result.Objects) != 1 {
						return state, ErrStudyInvalid
					}
					card := result.Objects[0]
					if card.Type == "pdfdoc" {
						card.Path = ""
					}
					card.Title = op.Title
					op.Materialized = &card
				}
				data, err := json.Marshal(draft)
				if err != nil {
					return state, err
				}
				if len(data) > 512<<10 {
					return state, ErrStudyLimit
				}
				previous, err := r.ReadFile(file)
				if err != nil {
					return state, err
				}
				if err = filecommit.PrivateBytes(r, file, data); err != nil {
					return state, err
				}
				oldDraft = previous
			}
			if e = planDeskChanges(&d, &draft, false); e != nil {
				return state, e
			}
		}
	case "undone":
		if state.State != "accepted" {
			return state, ErrStudyConflict
		}
		state.Retained, e = undoDeskChanges(&d, draft)
		if e != nil {
			return state, e
		}
	default:
		return state, ErrStudyInvalid
	}
	state.State, state.At = action, time.Now().Unix()
	lecture := id
	if InNotebook(ctx, id) {
		lecture = ""
	}
	_, e = l.saveStudyDecision(ctx, r, dir, lecture, d, &state)
	return state, e
}
