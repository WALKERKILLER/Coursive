package library

import (
	"cmp"
	"context"
	"encoding/json"
	"errors"
	"github.com/walkerkiller/coursive/daemon/internal/vault"
	"os"
	"path"
	"reflect"
	"slices"
	"strings"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/canvas"
	"github.com/walkerkiller/coursive/daemon/internal/canvasfiles"
	"github.com/walkerkiller/coursive/daemon/internal/vault/filecommit"
)

// DeskDraftPending checks a single draft before its undo receipt is retired.
func (l *Library) DeskDraftPending(ctx context.Context, id, task string) (bool, error) {
	defer l.entities.Acquire(l.boardKey(id))()
	root, dir, err := l.studyRoot(ctx, id)
	if err != nil {
		return false, err
	}
	defer root.Close()
	if _, err := canvas.ReadDeskDraft(root, dir, task); err != nil {
		return false, err
	}
	doc, err := canvas.ReadStudy(root, dir)
	if err != nil {
		return false, err
	}
	return canvas.DeskStatus(doc, task).State == "pending", nil
}

func (l *Library) DeskDrafts(ctx context.Context, id string) ([]DeskDraft, error) {
	defer l.entities.Acquire(l.boardKey(id))()
	r, dir, e := l.studyRoot(ctx, id)
	if e != nil {
		return nil, e
	}
	defer r.Close()
	d, e := canvas.ReadStudy(r, dir)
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
		if !ok || !canvas.NotebookID.MatchString(task) {
			continue
		}
		draft, e := canvas.ReadDeskDraft(r, dir, task)
		if e != nil {
			return nil, e
		}
		draft.Decision = canvas.DeskStatus(d, task)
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

func (l *Library) StageDeskDraft(ctx context.Context, id, task string, proposal DeskDraft) (DeskDraft, error) {
	l.entities.Lock()
	defer l.entities.Unlock()
	if !canvas.NotebookID.MatchString(task) || len(proposal.Operations) < 1 || len(proposal.Operations) > 80 || strings.TrimSpace(proposal.Title) == "" || len(proposal.Title) > 960 {
		return DeskDraft{}, ErrStudyInvalid
	}
	r, dir, e := l.studyRoot(ctx, id)
	if e != nil {
		return DeskDraft{}, e
	}
	defer r.Close()
	d, e := canvas.ReadStudy(r, dir)
	if e != nil {
		return DeskDraft{}, e
	}
	old, e := canvas.ReadDeskDraft(r, dir, task)
	if e == nil {
		if err := normalizeDeskOperations(&proposal, old.Materialization); err != nil {
			return old, err
		}
		same := slices.Clone(old.Operations)
		for i := range same {
			same[i].Materialized = nil
		}
		if old.Title != proposal.Title || old.Base != proposal.Base || !reflect.DeepEqual(same, proposal.Operations) {
			return old, canvas.DeskError("这个任务已提交其他草稿")
		}
		old.Decision = canvas.DeskStatus(d, task)
		return old, nil
	}
	if !errors.Is(e, os.ErrNotExist) {
		return DeskDraft{}, e
	}
	if d.BaseHash != proposal.Base {
		return DeskDraft{}, canvas.DeskError("请重新读取画布后提交草稿")
	}
	if err := normalizeDeskOperations(&proposal, 2); err != nil {
		return DeskDraft{}, err
	}
	proposal.ID = task
	proposal.SchemaVersion = canvasfiles.SchemaVersion
	proposal.Before = map[string]DeskPoint{}
	proposal.Decision = DeskDecision{}
	if e = canvas.PlanDeskChanges(&d, &proposal, true); e != nil {
		return DeskDraft{}, e
	}
	if slices.ContainsFunc(proposal.Operations, func(op DeskOperation) bool { return op.Op == "remove" || op.Op == "disconnect" }) {
		board, e := r.OpenRoot(dir)
		if e != nil {
			return DeskDraft{}, e
		}
		view, e := canvasfiles.Current(board)
		board.Close()
		if e != nil {
			return DeskDraft{}, e
		}
		if view.Token != proposal.Base {
			return DeskDraft{}, ErrStudyConflict
		}
		proposal.OriginalRecords = map[string]map[string]string{}
		for _, op := range proposal.Operations {
			if op.Op != "remove" && op.Op != "disconnect" {
				continue
			}
			refs := map[string]string{}
			remember := func(kind, id string) {
				if k, h := view.DeskRecord(kind, id); h != "" {
					refs[k] = h
				}
			}
			if op.Op == "remove" {
				remember("cards", op.ID)
			}
			for _, edge := range proposal.Edits[op.ID].Edges {
				remember("edges", edge.ID)
			}
			proposal.OriginalRecords[op.ID] = refs
		}
	}
	if e = canvas.ValidateStudy(d, r, dir, canvas.IsStandalone(ctx, id)); e != nil {
		return DeskDraft{}, e
	}
	if e = canvas.CheckedStudyDir(r, dir+"/study-drafts", true); e != nil {
		return DeskDraft{}, e
	}
	b, e := json.Marshal(proposal)
	if e != nil {
		return DeskDraft{}, e
	}
	if len(b) > 512<<10 {
		return DeskDraft{}, ErrStudyLimit
	}
	proposal.Decision = canvas.DeskStatus(d, task)
	return proposal, filecommit.PrivateBytes(r, dir+"/study-drafts/"+task+".json", b)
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
	l.entities.Lock()
	defer l.entities.Unlock()
	r, dir, e := l.studyRoot(ctx, id)
	if e != nil {
		return DeskDecision{}, e
	}
	defer r.Close()
	draft, e := canvas.ReadDeskDraft(r, dir, task)
	if e != nil {
		return DeskDecision{}, e
	}
	d, e := canvas.ReadStudy(r, dir)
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
			err = errors.Join(err, vault.At(r).RemoveAll(p))
		}
	}()
	state := canvas.DeskStatus(d, task)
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
			if (draft.Origin == DeskDraftExternal || slices.ContainsFunc(draft.Operations, func(op DeskOperation) bool { return op.Op == "update" || op.Op == "remove" || op.Op == "disconnect" })) && draft.Base != d.BaseHash {
				return state, canvas.DeskError("画布已改变，请重新读取基线")
			}
			if richDeskDraft(draft) {
				if verified == nil || draft.Base != d.BaseHash {
					return state, canvas.DeskError("请重新读取原件及画布后提交")
				}
				current, e := json.Marshal(draft.Operations)
				if e != nil || string(current) != string(originalOperations) {
					return state, ErrStudyConflict
				}
				draft.Operations = verified.Operations
				for i := range draft.Operations {
					op := &draft.Operations[i]
					if op.Op == "add_quiz_card" {
						q, err := l.Store.Quiz(ctx, op.QuizID)
						if err != nil || q.ID != op.QuizID {
							return state, ErrStudyConflict
						}
					}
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
				for _, p := range created {
					version, err := entryFingerprint(ctx, r, p)
					if err != nil {
						return state, err
					}
					if draft.AssetImages == nil {
						draft.AssetImages = map[string]string{}
					}
					draft.AssetImages[p] = version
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
			if e = canvas.PlanDeskChanges(&d, &draft, false); e != nil {
				return state, e
			}
		}
	case "undone":
		if state.State != "accepted" {
			return state, ErrStudyConflict
		}
		memory, err := canvas.ReadCanvasMemory(r, dir)
		if err != nil {
			return state, err
		}
		state.Retained, e = canvas.UndoDeskChanges(&d, draft, memory)
		if e != nil {
			return state, e
		}
	default:
		return state, ErrStudyInvalid
	}
	state.State, state.At = action, time.Now().Unix()
	lecture := id
	if canvas.IsStandalone(ctx, id) {
		lecture = ""
	}
	patch := canvasfiles.DeskPatch{Fields: map[string][]string{}, Restore: map[string]string{}}
	if action == "accepted" || action == "undone" {
		for _, op := range draft.Operations {
			if slices.Contains(state.Retained, op.ID) {
				continue
			}
			if op.Op == "update" {
				patch.Fields[op.ID] = op.Fields
			}
			if action == "undone" {
				for k, h := range draft.OriginalRecords[op.ID] {
					patch.Restore[k] = h
				}
			}
		}
	}
	_, e = l.saveStudyDecision(ctx, r, dir, lecture, d, &state, patch)
	return state, e
}
