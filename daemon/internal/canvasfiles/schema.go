package canvasfiles

import (
	"bytes"
	"encoding/json"
	"path"
	"strings"
)

// SchemaVersion versions the split records independently of the HTTP canvas.
const SchemaVersion = 1

// PortablePath is a local-library reference that has identical behavior on
// Windows, macOS and Android. The caller still checks scope and symlinks.
func PortablePath(p string) bool {
	return p != "" && p != "." && p != ".." &&
		!strings.HasPrefix(p, "/") && !strings.HasPrefix(p, "../") &&
		!strings.ContainsAny(p, "\\:\x00") && path.Clean(p) == p
}

func removeTransientBoardFields(board document) {
	for _, key := range []string{
		"base_hash", "storage_format", "camera", "viewport", "zoom", "pan",
		"selection", "selected", "selected_ids", "hover", "hovered", "drag",
		"drag_preview", "preview_draft", "draft_preview", "render_cache",
	} {
		delete(board, key)
	}
}

type materialRefs struct {
	Original        string `json:"original,omitempty"`
	Representation  string `json:"representation,omitempty"`
	CoursePath      string `json:"course_path,omitempty"`
	OriginalIsAsset bool   `json:"original_is_asset,omitempty"`
}

func stringField(row document, key string) string {
	var value string
	_ = json.Unmarshal(row[key], &value)
	return value
}

func putString(row document, key, value string) {
	if value != "" {
		row[key], _ = json.Marshal(value)
	}
}

func writeCard(row document) error {
	for _, key := range []string{"render_cache", "draft_preview", "selection", "selected", "hover", "hovered", "drag", "drag_preview"} {
		delete(row, key)
	}
	for _, key := range []string{"path", "source", "original_path", "document_id"} {
		if raw := row[key]; len(raw) > 0 {
			var value string
			if err := json.Unmarshal(raw, &value); err != nil || value != "" && !PortablePath(value) {
				return ErrInvalid
			}
		}
	}
	m := materialRefs{
		Original:       stringField(row, "source"),
		Representation: stringField(row, "path"),
		CoursePath:     stringField(row, "original_path"),
	}
	delete(row, "path")
	delete(row, "source")
	delete(row, "original_path")
	if stringField(row, "type") == "pdfdoc" && strings.Contains(m.Representation, "/.study-cache/") {
		m.Representation = ""
	}
	if m.Original != "" && m.Original == m.Representation {
		m.OriginalIsAsset = true
		m.Representation = ""
	}
	if m != (materialRefs{}) {
		row["material"], _ = json.Marshal(m)
	}
	return cardAnchors(row, true)
}

func readCard(row document) error {
	if raw := row["material"]; len(raw) > 0 {
		var m materialRefs
		if err := json.Unmarshal(raw, &m); err != nil {
			return ErrInvalid
		}
		putString(row, "source", m.Original)
		if m.OriginalIsAsset {
			m.Representation = m.Original
		}
		putString(row, "path", m.Representation)
		putString(row, "original_path", m.CoursePath)
		delete(row, "material")
	}
	for _, key := range []string{"path", "source", "original_path", "document_id"} {
		if value := stringField(row, key); value != "" && !PortablePath(value) {
			delete(row, key)
		}
	}
	return cardAnchors(row, false)
}

func cardAnchors(row document, writing bool) error {
	raw := row["sources"]
	if len(raw) == 0 || bytes.Equal(raw, []byte("null")) {
		return nil
	}
	var anchors []document
	if err := json.Unmarshal(raw, &anchors); err != nil {
		return ErrInvalid
	}
	for _, anchor := range anchors {
		if anchor == nil {
			return ErrInvalid
		}
		for _, key := range []string{"original_path", "document_id"} {
			if raw := anchor[key]; len(raw) > 0 {
				var p string
				if err := json.Unmarshal(raw, &p); err != nil || p != "" && !PortablePath(p) {
					if writing {
						return ErrInvalid
					}
					delete(anchor, key)
				}
			}
		}
		if writing {
			anchor["schemaVersion"], _ = json.Marshal(SchemaVersion)
			if err := writeLocation(anchor); err != nil {
				return err
			}
		} else {
			delete(anchor, "schemaVersion")
			if err := readLocation(anchor); err != nil {
				return err
			}
		}
	}
	row["sources"], _ = json.Marshal(anchors)
	return nil
}

type anchorInterval struct {
	Start json.RawMessage `json:"start,omitempty"`
	End   json.RawMessage `json:"end,omitempty"`
}

type anchorRegion struct {
	X      float64 `json:"x"`
	Y      float64 `json:"y"`
	Width  float64 `json:"width"`
	Height float64 `json:"height"`
}

type anchorLocation struct {
	Page      json.RawMessage `json:"page,omitempty"`
	Text      *anchorInterval `json:"text_utf16,omitempty"`
	Time      *anchorInterval `json:"time_ms,omitempty"`
	Region    *anchorRegion   `json:"region,omitempty"`
	InkRegion *anchorRegion   `json:"ink_region,omitempty"`
}

func writeLocation(anchor document) error {
	take := func(key string) json.RawMessage {
		value := anchor[key]
		delete(anchor, key)
		return value
	}
	location := anchorLocation{Page: take("page")}
	if from, to := take("start"), take("end"); len(from)+len(to) > 0 {
		location.Text = &anchorInterval{from, to}
	}
	if from, to := take("time_start_ms"), take("time_end_ms"); len(from)+len(to) > 0 {
		location.Time = &anchorInterval{from, to}
	}
	region := func(name string) (*anchorRegion, error) {
		raw := take(name)
		if len(raw) == 0 || bytes.Equal(raw, []byte("null")) {
			return nil, nil
		}
		var v []float64
		if json.Unmarshal(raw, &v) != nil || len(v) != 4 {
			return nil, ErrInvalid
		}
		return &anchorRegion{v[0], v[1], v[2], v[3]}, nil
	}
	var err error
	if location.Region, err = region("region"); err != nil {
		return err
	}
	if location.InkRegion, err = region("ink_region"); err != nil {
		return err
	}
	if location.Page != nil || location.Text != nil || location.Time != nil || location.Region != nil || location.InkRegion != nil {
		anchor["location"], _ = json.Marshal(location)
	}
	return nil
}

func readLocation(anchor document) error {
	raw := anchor["location"]
	if len(raw) == 0 {
		return nil
	}
	var location anchorLocation
	if err := json.Unmarshal(raw, &location); err != nil {
		return ErrInvalid
	}
	delete(anchor, "location")
	put := func(key string, value json.RawMessage) {
		if len(value) > 0 {
			anchor[key] = value
		}
	}
	put("page", location.Page)
	if r := location.Text; r != nil {
		put("start", r.Start)
		put("end", r.End)
	}
	if r := location.Time; r != nil {
		put("time_start_ms", r.Start)
		put("time_end_ms", r.End)
	}
	if r := location.Region; r != nil {
		anchor["region"], _ = json.Marshal([4]float64{r.X, r.Y, r.Width, r.Height})
	}
	if r := location.InkRegion; r != nil {
		anchor["ink_region"], _ = json.Marshal([4]float64{r.X, r.Y, r.Width, r.Height})
	}
	return nil
}

type orderRecord struct {
	SchemaVersion int      `json:"schemaVersion"`
	IDs           []string `json:"ids"`
}
type inkRecord struct {
	SchemaVersion int        `json:"schemaVersion"`
	Strokes       []document `json:"strokes"`
}

func readRows[T any](raw []byte, key string) ([]T, error) {
	// Earlier split files stored these arrays directly. Their original bytes
	// stay available so history from offline installations can still converge.
	if bytes.HasPrefix(bytes.TrimSpace(raw), []byte("[")) {
		var rows []T
		err := json.Unmarshal(raw, &rows)
		return rows, err
	}
	var envelope document
	if err := json.Unmarshal(raw, &envelope); err != nil {
		return nil, err
	}
	var version int
	if json.Unmarshal(envelope["schemaVersion"], &version) != nil || version < 1 {
		return nil, ErrInvalid
	}
	var rows []T
	err := json.Unmarshal(envelope[key], &rows)
	return rows, err
}
