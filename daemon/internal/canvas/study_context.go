package canvas

import (
	"crypto/sha256"
	"fmt"
	"math"
	"sort"
	"strconv"
	"strings"
	"unicode/utf16"
)

type StudyAnchor struct {
	SnapshotPage       bool      `json:"snapshotPage,omitempty"`
	SnapshotMaterialID string    `json:"snapshotMaterialId,omitempty"`
	SourceLectureID    string    `json:"source_lecture_id,omitempty"`
	OriginalPath       string    `json:"original_path,omitempty"`
	ID                 string    `json:"id"`
	WorkspaceID        string    `json:"canvasId"`
	ObjectID           string    `json:"objectId"`
	Kind               string    `json:"kind"`
	DocumentID         string    `json:"document_id,omitempty"`
	Page               int       `json:"page,omitempty"`
	Start              int       `json:"start,omitempty"`
	End                int       `json:"end,omitempty"`
	TimeStartMs        int64     `json:"time_start_ms,omitempty"`
	TimeEndMs          int64     `json:"time_end_ms,omitempty"`
	Fingerprint        string    `json:"fingerprint,omitempty"`
	Quote              string    `json:"quote,omitempty"`
	Region             []float64 `json:"region,omitempty"`
	InkRegion          []float64 `json:"ink_region,omitempty"`
	StrokeIDs          []string  `json:"stroke_ids,omitempty"`
	SpaceID            string    `json:"spaceId,omitempty"`
	MaterialID         string    `json:"materialId,omitempty"`
}

type StudyBrush struct {
	Family    string  `json:"family"`
	Opacity   float64 `json:"opacity"`
	Pressure  float64 `json:"pressure"`
	Smoothing float64 `json:"smoothing"`
	SquareTip bool    `json:"square_tip"`
}

type StudyBlock struct {
	Type     string     `json:"type"`
	Text     string     `json:"text,omitempty"`
	Items    []string   `json:"items,omitempty"`
	Columns  []string   `json:"columns,omitempty"`
	Rows     [][]string `json:"rows,omitempty"`
	Language string     `json:"language,omitempty"`
	Hint     string     `json:"hint,omitempty"`
	Answer   string     `json:"answer,omitempty"`
}

type StudyConnection struct {
	Color     uint32 `json:"color,omitempty"`
	Direction string `json:"direction,omitempty"`
	ShowLabel bool   `json:"show_label,omitempty"`
	ID        string `json:"id"`
	From      string `json:"from"`
	To        string `json:"to"`
	Label     string `json:"label"`
	FromEdge  string `json:"from_edge,omitempty"`
	ToEdge    string `json:"to_edge,omitempty"`
}

type StudySelection struct {
	ObjectID  string    `json:"object_id"`
	Start     int       `json:"start"`
	End       int       `json:"end"`
	Region    []float64 `json:"region"`
	StrokeIDs []string  `json:"stroke_ids"`
}

type StudyContextRequest struct {
	TextOffset    int                       `json:"text_offset,omitempty"`
	Selections    map[string]StudySelection `json:"selections,omitempty"`
	ObjectPages   map[string]int            `json:"object_pages,omitempty"`
	VideoRanges   map[string][]int64        `json:"video_ranges,omitempty"`
	Revision      int64                     `json:"revision"`
	Objects       []string                  `json:"objects"`
	Selection     StudySelection            `json:"selection"`
	IncludeVideo  bool                      `json:"include_video"`
	VideoMs       int64                     `json:"video_ms"`
	FromMs        int64                     `json:"from_ms"`
	ToMs          int64                     `json:"to_ms"`
	ObjectVideoMs map[string]int64          `json:"object_video_ms"`
}

type StudyContextSource struct {
	NextTextOffset int         `json:"next_text_offset,omitempty"`
	ID             string      `json:"id"`
	Label          string      `json:"label"`
	Kind           string      `json:"kind"`
	Availability   string      `json:"availability"`
	Text           string      `json:"text"`
	ImagePath      string      `json:"image_path,omitempty"`
	Anchor         StudyAnchor `json:"anchor"`
}

type StudyContext struct {
	WorkspaceID string               `json:"workspace_id"`
	Revision    int64                `json:"revision"`
	Sources     []StudyContextSource `json:"sources"`
	EditableIDs []string             `json:"editable_ids"`
	ObjectIDs   []string             `json:"object_ids"`
}

func StudyHash(s string) string { return fmt.Sprintf("%x", sha256.Sum256([]byte(s))) }

func StudyText(o StudyObject) string {
	if len(o.Blocks) == 0 {
		return o.Text
	}
	lines := []string{}
	for _, b := range o.Blocks {
		parts := append([]string{b.Text}, b.Items...)
		parts = append(parts, strings.Join(b.Columns, " | "))
		for _, r := range b.Rows {
			parts = append(parts, strings.Join(r, " | "))
		}
		parts = append(parts, b.Hint, b.Answer)
		nonempty := []string{}
		for _, v := range parts {
			if v != "" {
				nonempty = append(nonempty, v)
			}
		}
		lines = append(lines, strings.Join(nonempty, "\n"))
	}
	text := strings.Join(lines, "\n")
	if len(o.Responses) > 0 {
		keys := []string{}
		for k := range o.Responses {
			keys = append(keys, k)
		}
		sort.Strings(keys)
		text += "\n用户作答"
		for _, k := range keys {
			text += "\n" + k + ": " + o.Responses[k]
		}
	}
	return text
}

func ValidRegion(r []float64, normalized bool) bool {
	if len(r) == 0 {
		return true
	}
	if len(r) != 4 {
		return false
	}
	for _, v := range r {
		if !finite(v) {
			return false
		}
	}
	if r[2] <= 0 || r[3] <= 0 {
		return false
	}
	return !normalized || (r[0] >= 0 && r[1] >= 0 && r[0]+r[2] <= 1.000001 && r[1]+r[3] <= 1.000001)
}

func validateStudyContent(o StudyObject) error {
	bad := func() error { return fmt.Errorf("%w：知识结构或来源无效", ErrStudyInvalid) }
	if len(o.Responses) > 32 {
		return bad()
	}
	for k, v := range o.Responses {
		i, e := strconv.Atoi(k)
		if e != nil || i < 0 || i >= len(o.Blocks) || o.Blocks[i].Type != "exercise" || len(v) > 16000 {
			return bad()
		}
	}
	if len(o.Blocks) > 32 || len(o.Sources) > MaxStudyObjects+2 || o.Page < 0 || o.Page > 100000 || len(o.DocumentID) > 1000 || len(o.Generation) > 100 {
		return bad()
	}
	for _, b := range o.Blocks {
		switch b.Type {
		case "heading", "paragraph", "list", "steps", "table", "code", "math", "exercise":
		default:
			return bad()
		}
		if len(b.Text)+len(b.Hint)+len(b.Answer) > 48000 || len(b.Items) > 30 || len(b.Columns) > 8 || len(b.Rows) > 30 || len(b.Language) > 80 {
			return bad()
		}
		for _, v := range append(append([]string{}, b.Items...), b.Columns...) {
			if len(v) > 8000 {
				return bad()
			}
		}
		if b.Type == "table" && len(b.Columns) == 0 {
			return bad()
		}
		for _, row := range b.Rows {
			if len(row) != len(b.Columns) {
				return bad()
			}
			for _, v := range row {
				if len(v) > 8000 {
					return bad()
				}
			}
		}
	}
	for _, a := range o.Sources {
		if !ValidStudyAnchor(a) {
			return bad()
		}
	}
	return nil
}

func ValidStudyAnchor(a StudyAnchor) bool {
	if len(a.InkRegion) != 0 && (a.Kind != "ink" || len(a.StrokeIDs) == 0 || !ValidRegion(a.InkRegion, true)) {
		return false
	}
	if !ValidStudyID(strings.TrimPrefix(a.ID, "object-")) || len(a.WorkspaceID) > 100 || (a.ObjectID != "" && !ValidStudyID(a.ObjectID)) || len(a.DocumentID) > 1000 || a.Start < 0 || a.End < a.Start || a.End > 1000000 || a.TimeStartMs < 0 || a.TimeEndMs < a.TimeStartMs || a.TimeEndMs > 7*24*3600*1000 || len(a.Fingerprint) > 100 || len(a.Quote) > 8000 || len(a.StrokeIDs) > MaxStudyStrokes || !ValidRegion(a.Region, a.ObjectID != "") {
		return false
	}
	switch a.Kind {
	case "pdf", "text", "image", "video", "ink", "note", "explanation", "knowledge", "practice", "conversation":
	default:
		return false
	}
	for _, id := range a.StrokeIDs {
		if !ValidStudyID(id) {
			return false
		}
	}
	return true
}

// UTF-16 offsets are shared by SelectableText and JavaScript. Never split a surrogate pair.
func StudySlice(text string, start, end int) (string, error) {
	units := utf16.Encode([]rune(text))
	if start < 0 || end < start || end > len(units) {
		return "", ErrStudyInvalid
	}
	boundary := func(i int) bool {
		return i == 0 || i == len(units) || !(units[i] >= 0xdc00 && units[i] <= 0xdfff && units[i-1] >= 0xd800 && units[i-1] <= 0xdbff)
	}
	if !boundary(start) || !boundary(end) {
		return "", ErrStudyInvalid
	}
	return string(utf16.Decode(units[start:end])), nil
}

// studyRegionSpan returns the UTF-16 span of the page text covered by the
// words whose boxes lie at least half inside region; both use normalized page
// coordinates. Words between the first and last of them in reading order are
// part of the span, so a selection across lines reads as continuous text.
func StudyRegionSpan(boxes []StudyTextBox, region []float64) (int, int, bool) {
	if len(region) != 4 {
		return 0, 0, false
	}
	x0, y0, x1, y1 := region[0], region[1], region[0]+region[2], region[1]+region[3]
	start, end := -1, -1
	for _, b := range boxes {
		if b.W <= 0 || b.H <= 0 || b.End <= b.Start {
			continue
		}
		w := math.Min(x1, b.X+b.W) - math.Max(x0, b.X)
		h := math.Min(y1, b.Y+b.H) - math.Max(y0, b.Y)
		if w <= 0 || h <= 0 || w*h < b.W*b.H/2 {
			continue
		}
		if start < 0 || b.Start < start {
			start = b.Start
		}
		if b.End > end {
			end = b.End
		}
	}
	return start, end, start >= 0
}

func PathBase(p string) string { parts := strings.Split(p, "/"); return parts[len(parts)-1] }
