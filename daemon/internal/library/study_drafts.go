package library

import (
	"context"
	"encoding/json"
	"errors"
	"os"
	"regexp"
	"slices"
	"sort"
	"strings"
	"time"
)

type DraftAuthor struct {
	Kind  string `json:"kind"`
	ID    string `json:"id"`
	Label string `json:"label"`
}

type DraftOperation struct {
	ForkSnapshot string           `json:"fork_snapshot,omitempty"`
	CommitID     string           `json:"commit_id,omitempty"`
	Before       *StudyObject     `json:"before,omitempty"`
	ID           string           `json:"op_id"`
	Kind         string           `json:"op"`
	Status       string           `json:"status"`
	Card         *StudyObject     `json:"card,omitempty"`
	Connection   *StudyConnection `json:"connection,omitempty"`
	Fork         *ForkRequest     `json:"fork,omitempty"`
	EvidenceIDs  []string         `json:"evidence_ids"`
}

type CanvasDraft struct {
	SchemaVersion int              `json:"schema_version"`
	ID            string           `json:"draft_id"`
	CanvasID      string           `json:"canvas_id"`
	BaseHash      string           `json:"base_hash,omitempty"`
	BaseRevision  int64            `json:"base_revision"`
	Author        DraftAuthor      `json:"author"`
	Title         string           `json:"title"`
	Status        string           `json:"status"`
	Evidence      []StudyEvidence  `json:"evidence"`
	Operations    []DraftOperation `json:"operations"`
	CreatedAt     int64            `json:"created_at"`
}

func readDraft(h CanvasHandle, id string) (CanvasDraft, error) {
	var d CanvasDraft
	if !notebookID.MatchString(id) {
		return d, ErrStudyInvalid
	}
	dir := h.Dir + "/study-drafts"
	if err := checkedStudyDir(h.Root, dir, false); err != nil {
		return d, err
	}
	var raw json.RawMessage
	if err := readCanvasJSON(h.Root, dir+"/"+id+".json", &raw); err != nil {
		return d, err
	}
	return decodeStoredDraft(raw, id, h.CanonicalID)
}

func decodeStoredDraft(raw []byte, id, canvas string) (CanvasDraft, error) {
	var d CanvasDraft
	if len(raw) > 128<<10 {
		return d, ErrStudyLimit
	}
	if !notebookID.MatchString(id) || json.Unmarshal(raw, &d) != nil {
		return d, ErrStudyInvalid
	}
	if d.ID != id || d.CanvasID != canvas || d.SchemaVersion != 1 {
		return d, ErrStudyInvalid
	}
	if err := validateDraft(d); err != nil {
		return d, err
	}
	for _, op := range d.Operations {
		if !slices.Contains([]string{"pending", "accepted", "rejected"}, op.Status) || op.Kind == "fork_card" && op.Card == nil {
			return d, ErrStudyInvalid
		}
	}
	return d, nil
}

func writeDraft(h CanvasHandle, d CanvasDraft) error {
	data, err := json.Marshal(d)
	if err != nil {
		return err
	}
	if len(data) > 128<<10 {
		return ErrStudyLimit
	}
	dir := h.Dir + "/study-drafts"
	if err = checkedStudyDir(h.Root, dir, true); err != nil {
		return err
	}
	return writeStudyBytes(h.Root, dir+"/"+d.ID+".json", data)
}

func pendingDrafts(h CanvasHandle) ([]CanvasDraft, error) {
	drafts := []CanvasDraft{}
	dir := h.Dir + "/study-drafts"
	err := checkedStudyDir(h.Root, dir, false)
	if errors.Is(err, os.ErrNotExist) {
		return drafts, nil
	}
	if err != nil {
		return nil, err
	}
	folder, err := h.Root.Open(dir)
	if err != nil {
		return nil, err
	}
	defer folder.Close()
	names, err := folder.ReadDir(-1)
	if err != nil {
		return nil, err
	}
	for _, file := range names {
		id, ok := strings.CutSuffix(file.Name(), ".json")
		if !ok || !notebookID.MatchString(id) {
			continue
		}
		d, err := readDraft(h, id)
		if err != nil {
			if unavailableCanvasEntry(err) {
				continue
			}
			return nil, err
		}
		if slices.ContainsFunc(d.Operations, func(op DraftOperation) bool { return op.Status == "pending" }) {
			drafts = append(drafts, d)
		}
	}
	sort.Slice(drafts, func(i, j int) bool {
		if drafts[i].CreatedAt == drafts[j].CreatedAt {
			return drafts[i].ID < drafts[j].ID
		}
		return drafts[i].CreatedAt < drafts[j].CreatedAt
	})
	return drafts, nil
}

func (l *Library) ListDrafts(ctx context.Context, canvas string) ([]CanvasDraft, error) {
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
	h, err := l.openCanvasLocked(ctx, canvas)
	if err != nil {
		return nil, err
	}
	defer h.Root.Close()
	return pendingDrafts(h)
}

var draftBaseHash = regexp.MustCompile("^[0-9a-f]{64}$")

func validateDraft(d CanvasDraft) error {
	if d.BaseHash != "" && !draftBaseHash.MatchString(d.BaseHash) {
		return ErrStudyInvalid
	}
	if !slices.Contains([]string{"builtin", "external_mcp", "plugin", "scheduled"}, d.Author.Kind) || !validStudyID(d.Author.ID) || strings.TrimSpace(d.Author.Label) == "" || len(d.Author.Label) > 120 || strings.TrimSpace(d.Title) == "" || len(d.Title) > 500 || len(d.Operations) < 1 || len(d.Operations) > 64 {
		return ErrStudyInvalid
	}
	raw, err := json.Marshal(StudyTurnResult{SchemaVersion: 2, Evidence: d.Evidence})
	if err != nil || !validStudyTurnResult(raw) {
		return ErrStudyInvalid
	}
	evidence := map[string]bool{}
	for _, e := range d.Evidence {
		if e.Status != "verified" {
			return ErrStudyInvalid
		}
		evidence[e.ID] = true
	}
	seen := map[string]bool{}
	for _, op := range d.Operations {
		if !validStudyID(op.ID) || seen[op.ID] || len(op.EvidenceIDs) > 24 {
			return ErrStudyInvalid
		}
		seen[op.ID] = true
		for _, id := range op.EvidenceIDs {
			if !evidence[id] {
				return ErrStudyInvalid
			}
		}
		switch op.Kind {
		case "add", "add_widget", "update", "move":
			if op.Card == nil || op.Connection != nil || op.Fork != nil || !validStudyID(op.Card.ID) || op.Card.Origin != nil || op.Card.CommitID != "" || !finite(op.Card.X) || !finite(op.Card.Y) {
				return ErrStudyInvalid
			}
			if op.Kind == "add" && op.Card.Type != "markdown" || op.Kind == "add_widget" && (op.Card.Type != "widget" || op.Card.Widget == nil) {
				return ErrStudyInvalid
			}
		case "connect":
			e := op.Connection
			if e == nil || op.Card != nil || op.Fork != nil || !validStudyID(e.ID) || !validStudyID(e.From) || !validStudyID(e.To) || e.From == e.To {
				return ErrStudyInvalid
			}
		case "fork_card":
			if op.Fork == nil || op.Connection != nil || !validStudyID(op.Fork.SourceCardID) || !finite(op.Fork.X) || !finite(op.Fork.Y) {
				return ErrStudyInvalid
			}
		default:
			return ErrStudyInvalid
		}
	}
	return nil
}

func (l *Library) CreateDraft(ctx context.Context, canvas string, d CanvasDraft) (CanvasDraft, error) {
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
	h, err := l.openCanvasLocked(ctx, canvas)
	if err != nil {
		return CanvasDraft{}, err
	}
	defer h.Root.Close()
	doc, err := h.document()
	if err != nil {
		return CanvasDraft{}, err
	}
	return createDraftLocked(h, doc, d, studyID())
}

func createDraftLocked(h CanvasHandle, doc StudyDocument, d CanvasDraft, id string) (CanvasDraft, error) {
	for _, op := range d.Operations {
		if op.ForkSnapshot != "" {
			return CanvasDraft{}, ErrStudyInvalid
		}
	}
	if d.BaseRevision != doc.Revision || d.BaseHash != "" && d.BaseHash != doc.BaseHash {
		return CanvasDraft{}, ErrStudyConflict
	}
	if err := validateDraft(d); err != nil {
		return CanvasDraft{}, err
	}
	pending, err := pendingDrafts(h)
	if err != nil {
		return CanvasDraft{}, err
	}
	if len(pending) >= 64 {
		return CanvasDraft{}, ErrStudyLimit
	}
	d.SchemaVersion = 1
	d.ID = id
	d.CanvasID = h.CanonicalID
	d.Status = "pending"
	d.CreatedAt = time.Now().Unix()
	for i := range d.Operations {
		op := &d.Operations[i]
		op.Status = "pending"
		op.CommitID = ""
		op.Before = nil
		if op.Kind == "fork_card" && op.Card == nil {
			op.Card = &StudyObject{ID: studyID(), X: op.Fork.X, Y: op.Fork.Y, W: 320, H: 200}
		}
		if op.Kind == "add" || op.Kind == "add_widget" {
			op.Card.Sources = nil
			for _, ev := range d.Evidence {
				if slices.Contains(op.EvidenceIDs, ev.ID) {
					op.Card.Sources = append(op.Card.Sources, ev.Anchor)
				}
			}
		}
		if op.Kind == "update" || op.Kind == "move" {
			index := cardIndex(doc, op.Card.ID)
			if index < 0 {
				return CanvasDraft{}, ErrStudyInvalid
			}
			c := doc.Objects[index]
			op.Before = &StudyObject{ID: c.ID, X: c.X, Y: c.Y, Title: c.Title, Text: c.Text}
		}
	}
	layoutDraft(&d, doc)
	return d, writeDraft(h, d)
}

// An omitted selection means all pending operations. An explicit empty selection is a no-op.
func selectDraftOperations(d CanvasDraft, ids []string) (map[string]bool, error) {
	selected := map[string]bool{}
	for _, op := range d.Operations {
		if ids == nil || slices.Contains(ids, op.ID) {
			selected[op.ID] = true
		}
	}
	for _, id := range ids {
		if !selected[id] {
			return nil, ErrStudyInvalid
		}
	}
	return selected, nil
}

func (d *CanvasDraft) updateStatus() {
	pending, accepted := 0, 0
	for _, op := range d.Operations {
		switch op.Status {
		case "pending":
			pending++
		case "accepted":
			accepted++
		}
	}
	switch {
	case pending == 0 && accepted == 0:
		d.Status = "rejected"
	case pending == 0:
		d.Status = "applied"
	case accepted > 0:
		d.Status = "partially_applied"
	default:
		d.Status = "pending"
	}
}

func (l *Library) RejectDraft(ctx context.Context, canvas, id string, ids []string) (CanvasDraft, error) {
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
	h, err := l.openCanvasLocked(ctx, canvas)
	if err != nil {
		return CanvasDraft{}, err
	}
	defer h.Root.Close()
	d, err := readDraft(h, id)
	if err != nil {
		return d, err
	}
	selected, err := selectDraftOperations(d, ids)
	if err != nil {
		return d, err
	}
	changed := false
	for i, op := range d.Operations {
		if selected[op.ID] && op.Status == "pending" {
			d.Operations[i].Status = "rejected"
			changed = true
		}
	}
	if !changed {
		return d, nil
	}
	d.updateStatus()
	return d, writeDraft(h, d)
}
