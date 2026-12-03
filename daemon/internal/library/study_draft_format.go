package library

import (
	"bytes"
	"encoding/json"
	"slices"
)

// Current drafts retain partial decisions. A historical external draft is owned
// by its containing canvas and can only introduce unapproved plain-text cards.
func decodeStoredDraft(raw []byte, id, canvas string) (CanvasDraft, error) {
	var d CanvasDraft
	if len(raw) > 128<<10 {
		return d, ErrStudyLimit
	}
	if !notebookID.MatchString(id) || !json.Valid(raw) {
		return d, ErrStudyInvalid
	}
	var header struct {
		Legacy int `json:"schemaVersion"`
	}
	if err := json.Unmarshal(raw, &header); err != nil {
		return d, ErrStudyInvalid
	}
	if header.Legacy != 0 {
		var old struct {
			Schema                  int `json:"schemaVersion"`
			Origin, ID, Title, Base string
			Operations              []struct {
				Op, ID, Layer, Title, Text string
				X, Y                       *float64
			}
		}
		decoder := json.NewDecoder(bytes.NewReader(raw))
		decoder.DisallowUnknownFields()
		if err := decoder.Decode(&old); err != nil || old.Schema != 1 || old.Origin != "external" || old.ID != id || !partHash(old.Base) || len(old.Operations) > 64 {
			return d, ErrStudyInvalid
		}
		d = CanvasDraft{SchemaVersion: 1, ID: id, CanvasID: canvas, Title: old.Title, Status: "pending", BaseHash: old.Base,
			Author: DraftAuthor{Kind: "external_mcp", ID: "external", Label: "External"}}
		for _, op := range old.Operations {
			if op.Op != "add" || op.X == nil || op.Y == nil || !validStudyID(op.Layer) || len(op.Title) > 960 {
				return CanvasDraft{}, ErrStudyInvalid
			}
			card := StudyObject{ID: op.ID, Type: "markdown", Layer: op.Layer, X: *op.X, Y: *op.Y, W: 320, H: 200, Title: op.Title, Text: op.Text}
			d.Operations = append(d.Operations, DraftOperation{ID: op.ID, Kind: "add", Card: &card, Status: "pending"})
		}
	} else if err := json.Unmarshal(raw, &d); err != nil {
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
