package library

import (
	"context"
	"crypto/sha256"
	"encoding/json"
	"fmt"
	"math"
	"path"
	"slices"
	"sort"
	"strconv"
	"strings"
	"unicode/utf16"

	"github.com/walkerkiller/coursive/daemon/internal/office"
)

type StudyAnchor struct {
	SourceLectureID string    `json:"source_lecture_id,omitempty"`
	OriginalPath    string    `json:"original_path,omitempty"`
	ID              string    `json:"id"`
	WorkspaceID     string    `json:"workspace_id"`
	ObjectID        string    `json:"object_id"`
	Kind            string    `json:"kind"`
	DocumentID      string    `json:"document_id,omitempty"`
	Page            int       `json:"page,omitempty"`
	Start           int       `json:"start,omitempty"`
	End             int       `json:"end,omitempty"`
	TimeStartMs     int64     `json:"time_start_ms,omitempty"`
	TimeEndMs       int64     `json:"time_end_ms,omitempty"`
	Fingerprint     string    `json:"fingerprint,omitempty"`
	Quote           string    `json:"quote,omitempty"`
	InkRegion       []float64 `json:"ink_region,omitempty"`
	Region          []float64 `json:"region,omitempty"`
	StrokeIDs       []string  `json:"stroke_ids,omitempty"`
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
	CommitID  string `json:"commit_id,omitempty"`
	FromEdge  string `json:"from_edge,omitempty"`
	ToEdge    string `json:"to_edge,omitempty"`
	ID        string `json:"id"`
	From      string `json:"from"`
	To        string `json:"to"`
	Label     string `json:"label"`
}
type StudySelection struct {
	ObjectID  string    `json:"object_id"`
	Start     int       `json:"start"`
	End       int       `json:"end"`
	Region    []float64 `json:"region"`
	StrokeIDs []string  `json:"stroke_ids"`
}
type StudyContextRequest struct {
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

// Context, snapshots and on-canvas asides share the same source envelope.
const maxStudySources = 24

func (q StudyContextRequest) sourceCount() int {
	count := len(q.Objects)
	if len(q.Selection.StrokeIDs) > 0 {
		count++ // All selected strokes form one anchored source.
	}
	if q.IncludeVideo && !slices.Contains(q.Objects, "lecture") {
		count++
	}
	return count
}

// studyTextPrefix preserves complete Unicode characters and reports UTF-16 units.
func studyTextPrefix(text string, limit int) (string, int) {
	used := 0
	for offset, r := range text {
		width := utf16.RuneLen(r)
		if used+width > limit {
			return text[:offset], used
		}
		used += width
	}
	return text, used
}

type StudyContextSource struct {
	ID           string      `json:"id"`
	Label        string      `json:"label"`
	Kind         string      `json:"kind"`
	Availability string      `json:"availability"`
	Text         string      `json:"text"`
	ImagePath    string      `json:"image_path,omitempty"`
	Anchor       StudyAnchor `json:"anchor"`
}
type StudyContext struct {
	WorkspaceID string               `json:"workspace_id"`
	Revision    int64                `json:"revision"`
	Sources     []StudyContextSource `json:"sources"`
	EditableIDs []string             `json:"editable_ids"`
	ObjectIDs   []string             `json:"object_ids"`
}

func studyHash(s string) string { return fmt.Sprintf("%x", sha256.Sum256([]byte(s))) }
func studyText(o StudyObject) string {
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
func validRegion(r []float64, normalized bool) bool {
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
	if len(o.Blocks) > 32 || len(o.Sources) > maxStudySources || o.Page < 0 || o.Page > 100000 || len(o.DocumentID) > 1000 || len(o.Generation) > 100 {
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
		if !validStudyAnchor(a) {
			return bad()
		}
	}
	return nil
}

func validStudyAnchor(a StudyAnchor) bool {
	if len(a.InkRegion) != 0 && (a.Kind != "ink" || len(a.StrokeIDs) == 0 || !validRegion(a.InkRegion, true)) {
		return false
	}
	if !validStudyID(strings.TrimPrefix(a.ID, "object-")) || len(a.WorkspaceID) > 100 || (a.ObjectID != "" && !validStudyID(a.ObjectID)) || len(a.DocumentID) > 1000 || a.Start < 0 || a.End < a.Start || a.End > 1000000 || a.TimeStartMs < 0 || a.TimeEndMs < a.TimeStartMs || a.TimeEndMs > 7*24*3600*1000 || len(a.Fingerprint) > 100 || len(a.Quote) > 8000 || len(a.StrokeIDs) > 500 || !validRegion(a.Region, a.ObjectID != "") {
		return false
	}
	switch a.Kind {
	case "file", "group", "pdf", "text", "image", "video", "ink", "note", "explanation", "knowledge", "practice":
	default:
		return false
	}
	for _, id := range a.StrokeIDs {
		if !validStudyID(id) {
			return false
		}
	}
	return true
}

// UTF-16 offsets are shared by SelectableText and JavaScript. Never split a surrogate pair.
func studySlice(text string, start, end int) (string, error) {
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

// StudyContext resolves only explicitly reviewed, visible identifiers against one saved revision.
func (l *Library) StudyContext(ctx context.Context, id string, q StudyContextRequest) (StudyContext, error) {
	return l.canvasContext(ctx, "lec:"+id, id, q)
}
func (l *Library) CanvasContext(ctx context.Context, canvas string, q StudyContextRequest) (StudyContext, error) {
	if notebookID.MatchString(canvas) {
		canvas = "nb:" + canvas
	}
	return l.canvasContext(ctx, canvas, canvas, q)
}
func (l *Library) canvasContext(ctx context.Context, canvas, id string, q StudyContextRequest) (StudyContext, error) {
	lecture, hasLecture := strings.CutPrefix(canvas, "lec:")
	out := StudyContext{WorkspaceID: id, Sources: []StudyContextSource{}, EditableIDs: []string{}, ObjectIDs: []string{}}
	if len(q.Selections) > maxStudySources || len(q.ObjectPages) > maxStudySources || len(q.VideoRanges) > maxStudySources || q.sourceCount() > maxStudySources || len(q.Selection.StrokeIDs) > 500 || q.VideoMs < 0 || q.VideoMs > 7*24*3600*1000 {
		return out, ErrStudyLimit
	}
	if len(q.ObjectVideoMs) > maxStudySources {
		return out, ErrStudyLimit
	}
	for _, ms := range q.ObjectVideoMs {
		if ms < 0 || ms > 7*24*3600*1000 {
			return out, ErrStudyInvalid
		}
	}
	d, e := l.CanvasDocument(ctx, canvas, nil)
	if e != nil {
		return out, e
	}
	out.Revision = d.Revision
	if q.Revision != d.Revision {
		return out, ErrStudyConflict
	}
	visible := map[string]bool{}
	editable := map[string]bool{}
	for _, a := range d.Layers {
		visible[a.ID] = a.Visible
		editable[a.ID] = a.Visible && !a.Locked
	}
	chosen := map[string]bool{}
	for _, v := range q.Objects {
		if chosen[v] {
			return out, ErrStudyInvalid
		}
		chosen[v] = true
	}
	objects := map[string]StudyObject{}
	for _, o := range d.Objects {
		objects[o.ID] = o
	}
	if q.Selection.ObjectID != "" && !chosen[q.Selection.ObjectID] {
		return out, ErrStudyInvalid
	}
	for key, selection := range q.Selections {
		if !chosen[key] || selection.ObjectID != key || len(selection.StrokeIDs) > 0 {
			return out, ErrStudyInvalid
		}
	}
	budget := 24000
	var noteCanvas CanvasHandle
	for i, oid := range q.Objects {
		o, ok := objects[oid]
		if !ok || !visible[o.Layer] {
			return out, ErrStudyInvalid
		}
		out.ObjectIDs = append(out.ObjectIDs, oid)
		if o.Generation != "" && editable[o.Layer] {
			out.EditableIDs = append(out.EditableIDs, oid)
		}
		if o.courseStream() && o.SourceLectureID == lecture && o.ID == "lecture" {
			continue
		}
		if page := q.ObjectPages[o.ID]; page > 0 {
			o.Page = page
		}
		var boxes []StudyTextBox
		if o.Type == "pdfdoc" {
			page, err := l.CanvasPDFPage(ctx, canvas, o.Source, o.Page)
			if err != nil {
				return out, err
			}
			o.Text = page.Text
			o.Path = page.File
			// Regions on a rotated card are not in page orientation; they stay visual.
			if o.QuarterTurns%4 == 0 && o.Rotation == 0 {
				boxes = page.Boxes
			}
		}
		availability := "text"
		if o.Type == "file" {
			availability = "file_metadata"
		}
		if o.Type == "markdown" && o.Generation == "office-original" && o.Text == "" && budget > 0 {
			original, err := l.CanvasSource(ctx, canvas, o.Source)
			if err == nil {
				o.Text, err = office.Read(ctx, original, strings.ToLower(path.Ext(o.Source)))
				original.Close()
			}
			if ctx.Err() != nil {
				return out, ctx.Err()
			}
			switch {
			case err != nil:
				availability = "office_text_unavailable"
			case o.Text == "":
				availability = "office_no_text"
			}
		}
		selection := q.Selection
		if scoped, ok := q.Selections[o.ID]; ok {
			selection = scoped
		}
		text := studyText(o)
		if o.externalNote() {
			if noteCanvas.Root == nil {
				noteCanvas, e = l.resolveCanvas(ctx, canvas)
				if e != nil {
					return out, e
				}
				defer noteCanvas.Root.Close()
			}
			n, err := l.cardNote(ctx, noteCanvas, o)
			if err != nil {
				return out, err
			}
			text = n.Body
		}
		anchor := StudyAnchor{ID: "object-" + o.ID, WorkspaceID: id, ObjectID: o.ID, Kind: o.Type, DocumentID: o.DocumentID, Page: o.Page, SourceLectureID: o.SourceLectureID, OriginalPath: o.OriginalPath, Fingerprint: studyHash(text)}
		// Anchors describe the source medium for evidence and text offsets.
		switch anchor.Kind {
		case "markdown":
			anchor.Kind = "text"
		case "pdfdoc":
			anchor.Kind = "pdf"
		}
		if (o.Type == "pdf" || o.Type == "pdfdoc") && anchor.DocumentID == "" {
			anchor.DocumentID = o.Source
		}
		if (o.Type == "pdf" || o.Type == "pdfdoc") && anchor.Page == 0 {
			fmt.Sscanf(pathBase(o.Path), "page-%d.png", &anchor.Page)
		}
		if selection.ObjectID == o.ID {
			if !validRegion(selection.Region, true) {
				return out, ErrStudyInvalid
			}
			anchor.Region = selection.Region
			if selection.End > selection.Start {
				text, e = studySlice(text, selection.Start, selection.End)
				if e != nil {
					return out, e
				}
				anchor.Start = selection.Start
				anchor.End = selection.End
			} else if start, end, ok := studyRegionSpan(boxes, anchor.Region); ok {
				// A region on a page reads the words actually under it.
				text, e = studySlice(text, start, end)
				if e != nil {
					return out, e
				}
				anchor.Start = start
				anchor.End = end
			} else if len(anchor.Region) > 0 {
				text = ""
			}
		}
		if text == "" && len(anchor.Region) > 0 {
			availability = "vision_required"
		}
		image := ""
		if (o.Type == "pdf" || o.Type == "pdfdoc") || o.Type == "image" {
			asset, e := l.CanvasSource(ctx, canvas, o.Path)
			if e != nil {
				return out, e
			}
			asset.Close()
			image = o.Path
			if strings.TrimSpace(text) == "" {
				availability = "vision_required"
			}
		}
		if o.Type == "video" {
			availability = "transcript_missing; selected local clip can be transcribed on demand"
			at := q.ObjectVideoMs[o.ID]
			anchor.TimeStartMs = int64(math.Max(0, float64(at-45000)))
			anchor.TimeEndMs = at + 15000
			if span := q.VideoRanges[o.ID]; len(span) == 2 {
				anchor.TimeStartMs = span[0]
				anchor.TimeEndMs = span[1]
			}
			if anchor.TimeStartMs < 0 || anchor.TimeEndMs <= anchor.TimeStartMs || anchor.TimeEndMs-anchor.TimeStartMs > 180000 {
				return out, ErrStudyInvalid
			}
			image = ""
			if clip, ok := l.CachedStudyClip(ctx, canvas, o.ID, anchor.TimeStartMs, anchor.TimeEndMs); ok {
				text = clip.Text
				image = clip.ImagePath
				availability = clip.Availability
				anchor.Fingerprint = clip.Fingerprint
			}
		}
		// Share the bounded excerpt among the remaining selected objects.
		remaining := len(q.Objects) - i
		if q.IncludeVideo && !slices.Contains(q.Objects[i:], "lecture") {
			remaining++
		}
		text, used := studyTextPrefix(text, budget/remaining)
		budget -= used
		if anchor.End == 0 && o.Type != "video" {
			anchor.End = used
		}
		anchor.Quote, _ = studyTextPrefix(text, 1500)
		out.Sources = append(out.Sources, StudyContextSource{ID: anchor.ID, Label: o.Title, Kind: o.Type, Availability: availability, Text: text, ImagePath: image, Anchor: anchor})
	}
	if len(q.Selection.StrokeIDs) > 0 {
		if len(out.Sources) >= maxStudySources {
			return out, ErrStudyLimit
		}
		wanted := map[string]bool{}
		for _, v := range q.Selection.StrokeIDs {
			wanted[v] = true
		}
		selected := []StudyStroke{}
		for _, s := range d.Strokes {
			if wanted[s.ID] && visible[s.Layer] {
				selected = append(selected, s)
				delete(wanted, s.ID)
			}
		}
		if len(wanted) > 0 || !validRegion(q.Selection.Region, q.Selection.ObjectID != "") {
			return out, ErrStudyInvalid
		}
		raw, _ := json.Marshal(selected)
		a := StudyAnchor{ID: "selected-ink", WorkspaceID: id, ObjectID: q.Selection.ObjectID, Kind: "ink", Region: q.Selection.Region, StrokeIDs: q.Selection.StrokeIDs, Fingerprint: studyHash(string(raw))}
		if len(selected) > 0 {
			a.Page = selected[0].Page
		}
		out.Sources = append(out.Sources, StudyContextSource{ID: a.ID, Label: "选中的手写与圈画", Kind: "ink", Availability: "vision_required", Anchor: a})
	}
	if q.IncludeVideo {
		if len(out.Sources) >= maxStudySources {
			return out, ErrStudyLimit
		}
		if !hasLecture {
			return out, ErrStudyInvalid
		}
		from, to := q.FromMs, q.ToMs
		if to == 0 {
			from = int64(math.Max(0, float64(q.VideoMs-45000)))
			to = q.VideoMs + 15000
		}
		if from < 0 || to <= from || to-from > 180000 || to > 7*24*3600*1000 {
			return out, ErrStudyInvalid
		}
		segments, e := l.Store.Segments(ctx, lecture, from, to)
		if e != nil {
			return out, e
		}
		var b strings.Builder
		for _, s := range segments {
			line := fmt.Sprintf("[%d–%d ms] %s\n", s.StartMs, s.EndMs, s.Text)
			if b.Len()+len(line) > 24000 {
				break
			}
			b.WriteString(line)
		}
		text := b.String()
		availability := "timestamped_transcript"
		if text == "" {
			availability = "transcript_missing; start transcription in the existing player"
		}
		image := ""
		fingerprint := studyHash(text)
		if clip, ok := l.CachedStudyClip(ctx, lecture, "lecture", from, to); ok {
			image = clip.ImagePath
			if text == "" {
				text = clip.Text
				availability = clip.Availability
				fingerprint = clip.Fingerprint
			}
		}
		text, _ = studyTextPrefix(text, budget)
		a := StudyAnchor{ID: "lecture-video", WorkspaceID: id, ObjectID: "lecture", Kind: "video", TimeStartMs: from, TimeEndMs: to, Fingerprint: fingerprint}
		out.Sources = append(out.Sources, StudyContextSource{ID: a.ID, Label: "当前课程视频的邻近讲解", Kind: "video", Availability: availability, Text: text, ImagePath: image, Anchor: a})
	}
	return out, nil
}

// studyRegionSpan returns the UTF-16 span of the page text covered by the
// words whose boxes lie at least half inside region; both use normalized page
// coordinates. Words between the first and last of them in reading order are
// part of the span, so a selection across lines reads as continuous text.
func studyRegionSpan(boxes []StudyTextBox, region []float64) (int, int, bool) {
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

func pathBase(p string) string { parts := strings.Split(p, "/"); return parts[len(parts)-1] }
