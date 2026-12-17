package canvas

import (
	"encoding/json"
	"fmt"
	"io"
	"os"
	"slices"
	"strings"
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
	QuizID          string   `json:"quiz_id,omitempty"`
	Fields          []string `json:"fields,omitempty"`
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

type DeskEditSnapshot struct {
	EdgePositions []int             `json:"edge_positions,omitempty"`
	Card          *StudyObject      `json:"card,omitempty"`
	Position      int               `json:"position"`
	Edges         []StudyConnection `json:"edges,omitempty"`
}

type DeskDraft struct {
	AssetImages     map[string]string            `json:"asset_images,omitempty"`
	OriginalRecords map[string]map[string]string `json:"original_records,omitempty"`
	Edits           map[string]DeskEditSnapshot  `json:"edits,omitempty"`
	Materialization int                          `json:"materialization,omitempty"`
	SchemaVersion   int                          `json:"schemaVersion,omitempty"`
	Origin          DeskDraftOrigin              `json:"origin,omitempty"`
	ID              string                       `json:"id"`
	Title           string                       `json:"title"`
	Base            string                       `json:"base"`
	Operations      []DeskOperation              `json:"operations"`
	Before          map[string]DeskPoint         `json:"before,omitempty"`
	Decision        DeskDecision                 `json:"decision,omitzero"`
}

func DeskStatus(d StudyDocument, id string) DeskDecision {
	for _, state := range d.DeskDecisions {
		if state.ID == id {
			return state
		}
	}
	return DeskDecision{ID: id, State: "pending"}
}

func ReadDeskDraft(r *os.Root, dir, task string) (DeskDraft, error) {
	var draft DeskDraft
	if !NotebookID.MatchString(task) {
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

func DeskNote(op DeskOperation) StudyObject {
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

func DeskError(msg string) error { return fmt.Errorf("%w：%s", ErrStudyConflict, msg) }

func PlanDeskChanges(d *StudyDocument, draft *DeskDraft, capture bool) error {
	used := map[string]bool{}
	for _, op := range draft.Operations {
		if !ValidStudyID(op.ID) || used[op.ID] {
			return ErrStudyInvalid
		}
		used[op.ID] = true
		card := deskCard(d, op.ID)
		switch op.Op {
		case "update", "remove", "disconnect":
			if err := planDeskEdit(d, draft, op, capture); err != nil {
				return err
			}
		case "move", "add", "add_material_card", "add_lecture_card", "add_quiz_card":
			if op.X == nil || op.Y == nil || !finite(*op.X) || !finite(*op.Y) || op.From != "" || op.To != "" || op.FromEdge != "" || op.ToEdge != "" {
				return ErrStudyInvalid
			}
			if op.Op != "move" {
				if card != nil || !deskEditable(d, op.Layer) {
					return DeskError("新增卡片标识或图层已改变")
				}
				if strings.TrimSpace(op.Title) == "" || len(op.Title) > 960 || len(op.Text) > 64000 {
					return ErrStudyInvalid
				}
				d.Objects = append(d.Objects, DeskNote(op))
				continue
			}
			if op.Layer != "" || op.Title != "" || op.Text != "" {
				return ErrStudyInvalid
			}
			if card == nil || card.PositionLocked || !deskEditable(d, card.Layer) || deskAnchoredInk(d, card.ID) {
				return DeskError("卡片已移动、锁定或有随卡手写")
			}
			before := DeskPoint{card.X, card.Y}
			if capture {
				draft.Before[card.ID] = before
				if draft.Origin == DeskDraftExternal {
					if draft.Edits == nil {
						draft.Edits = map[string]DeskEditSnapshot{}
					}
					copy := *card
					draft.Edits[card.ID] = DeskEditSnapshot{Card: &copy}
				}
			} else if original, ok := draft.Before[card.ID]; !ok || original != before {
				return DeskError("卡片位置已改变")
			}
			card.X, card.Y = *op.X, *op.Y
		case "connect":
			if op.X != nil || op.Y != nil || op.Title != "" || op.Text != "" || op.Layer != "" || op.From == op.To {
				return ErrStudyInvalid
			}
			a, b := deskCard(d, op.From), deskCard(d, op.To)
			if a == nil || b == nil || !deskEditable(d, a.Layer) || !deskEditable(d, b.Layer) || card != nil || slices.ContainsFunc(d.Connections, func(c StudyConnection) bool { return c.ID == op.ID }) {
				return DeskError("连线端点或标识已改变")
			}
			d.Connections = append(d.Connections, deskEdge(op))
		default:
			return ErrStudyInvalid
		}
	}
	return nil
}

func UndoDeskChanges(d *StudyDocument, draft DeskDraft, memory ...CanvasMemory) ([]string, error) {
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
			unchanged := true
			if saved := draft.Edits[op.ID].Card; saved != nil {
				expected := *saved
				expected.X, expected.Y = *op.X, *op.Y
				unchanged = sameDeskCard(*card, expected)
			}
			if unchanged && card.X == *op.X && card.Y == *op.Y && !card.PositionLocked && deskEditable(d, card.Layer) && !deskAnchoredInk(d, card.ID) {
				card.X, card.Y = before.X, before.Y
			} else {
				keep = true
			}
		case "update", "remove", "disconnect":
			keep = !undoDeskEdit(d, draft.Edits[op.ID], op)
		case "add", "add_material_card", "add_lecture_card", "add_quiz_card":
			if card == nil {
				continue
			}
			if op.X == nil || op.Y == nil {
				return nil, ErrStudyInvalid
			}
			expected := DeskNote(op)
			// The reader materializes its default page aspect on a round trip,
			// even for a text card which has no page.
			if card.PageAspect == 0.75 {
				expected.PageAspect = card.PageAspect
			}
			keep = (len(memory) > 0 && !memory[0].Cards[op.ID].Empty()) || !sameDeskCard(*card, expected) || !deskEditable(d, card.Layer) || deskAnchoredInk(d, op.ID) ||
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
