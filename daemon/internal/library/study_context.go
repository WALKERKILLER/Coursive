package library

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"os"
	"path/filepath"
	"strings"
	"unicode/utf16"

	"github.com/walkerkiller/coursive/daemon/internal/canvas"
	"github.com/walkerkiller/coursive/daemon/internal/office"
)

// StudyContext resolves only explicitly reviewed, visible identifiers against one saved revision.
func (l *Library) StudyContext(ctx context.Context, id string, q StudyContextRequest) (StudyContext, error) {
	out := StudyContext{WorkspaceID: id, Sources: []StudyContextSource{}, EditableIDs: []string{}, ObjectIDs: []string{}}
	if len(q.Selections) > canvas.MaxStudyObjects || len(q.ObjectPages) > canvas.MaxStudyObjects || len(q.VideoRanges) > canvas.MaxStudyObjects || len(q.Objects) > canvas.MaxStudyObjects || len(q.Selection.StrokeIDs) > canvas.MaxStudyStrokes || q.VideoMs < 0 || q.VideoMs > 7*24*3600*1000 {
		return out, ErrStudyLimit
	}
	if len(q.ObjectVideoMs) > canvas.MaxStudyObjects {
		return out, ErrStudyLimit
	}
	for _, ms := range q.ObjectVideoMs {
		if ms < 0 || ms > 7*24*3600*1000 {
			return out, ErrStudyInvalid
		}
	}
	if q.TextOffset < 0 || (q.TextOffset > 0 && len(q.Objects) != 1) {
		return out, ErrStudyInvalid
	}
	if canvas.IsStandalone(ctx, id) && q.IncludeVideo {
		return out, ErrStudyInvalid
	}
	d, e := l.StudyCanvas(ctx, id)
	if e != nil {
		return out, e
	}
	g := l.Native.Snapshot()
	if !canvas.IsStandalone(ctx, id) {
		if board, ok := g.Lecture(id); ok {
			out.WorkspaceID = board.ID
		}
	}
	owner := g.Canvases[out.WorkspaceID].SpaceID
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
	for i, oid := range q.Objects {
		o, ok := objects[oid]
		if !ok || !visible[o.Layer] {
			return out, ErrStudyInvalid
		}
		if o.Type == "text" && o.Generation == "linked-note" {
			if canvas.IsStandalone(ctx, id) {
				return out, ErrStudyInvalid
			}
			note, err := l.Store.Note(ctx, o.DocumentID)
			if err != nil {
				return out, err
			}
			lecture, err := l.Store.Lecture(ctx, id)
			if err != nil || note.CourseID != lecture.CourseID {
				return out, ErrStudyInvalid
			}
			o.Text, o.Title = note.Body, note.Title
		}
		if o.Type == "conversation" {
			// Only a visible on-canvas aside supplies its displayed answer.
			if o.Generation != "selection-aside" && o.Generation != "markdown-aside" {
				return out, ErrStudyInvalid
			}
			thread, err := l.StudyConversation(ctx, id, o.ConversationID, nil)
			if err != nil {
				return out, err
			}
			for i := len(thread.Turns) - 1; i >= 0; i-- {
				turn := thread.Turns[i]
				if turn.State == "done" {
					o.Text = strings.TrimSpace(turn.Question + "\n" + turn.Answer)
					break
				}
			}
		}
		out.ObjectIDs = append(out.ObjectIDs, oid)
		if o.Generation != "" && editable[o.Layer] {
			out.EditableIDs = append(out.EditableIDs, oid)
		}
		if o.Type == "lecture" {
			continue
		}
		savedPage := o.Page
		if page := q.ObjectPages[o.ID]; page > 0 {
			o.Page = page
		}
		var boxes []StudyTextBox
		missingMedia := false
		if o.Type == "pdfdoc" {
			page, err := l.canvasPDFPage(ctx, id, o.Source, o.Page, canvas.IsStandalone(ctx, id))
			if err != nil {
				if !errors.Is(err, os.ErrNotExist) {
					return out, err
				}
				missingMedia = true
				if o.Page != savedPage {
					o.Text = ""
				}
			} else {
				o.Text = page.Text
				o.Path = page.File
				// Regions of rotated cards stay in visual coordinates.
				if o.QuarterTurns%4 == 0 && o.Rotation == 0 {
					boxes = page.Boxes
				}
			}
		}
		officeStatus := ""
		if o.Generation == "office-original" && o.Text == "" && budget > 0 {
			file, err := l.StudySource(ctx, id, o.Source)
			if err == nil {
				o.Text, err = office.Read(ctx, file, strings.ToLower(filepath.Ext(o.Source)))
				file.Close()
			}
			if ctx.Err() != nil {
				return out, ctx.Err()
			}
			if err != nil {
				officeStatus = "office_text_unavailable"
			} else if o.Text == "" {
				officeStatus = "office_no_text"
			}
		}
		selection := q.Selection
		if scoped, ok := q.Selections[o.ID]; ok {
			selection = scoped
		}
		text := canvas.StudyText(o)
		anchor := StudyAnchor{ID: "object-" + o.ID, WorkspaceID: out.WorkspaceID, SpaceID: owner, ObjectID: o.ID, Kind: o.Type, DocumentID: o.DocumentID, Page: o.Page, SourceLectureID: o.SourceLectureID, OriginalPath: o.OriginalPath, Fingerprint: canvas.StudyHash(text)}
		// Paged PDF cards still use the PDF source-anchor contract.
		if anchor.Kind == "pdfdoc" {
			anchor.Kind = "pdf"
		}
		if (o.Type == "pdf" || o.Type == "pdfdoc") && anchor.DocumentID == "" {
			anchor.DocumentID = o.Source
		}
		if (o.Type == "pdf" || o.Type == "pdfdoc") && anchor.Page == 0 {
			fmt.Sscanf(canvas.PathBase(o.Path), "page-%d.png", &anchor.Page)
		}
		if selection.ObjectID == o.ID {
			if !canvas.ValidRegion(selection.Region, true) {
				return out, ErrStudyInvalid
			}
			anchor.Region = selection.Region
			if selection.End > selection.Start {
				text, e = canvas.StudySlice(text, selection.Start, selection.End)
				if e != nil {
					return out, e
				}
				anchor.Start = selection.Start
				anchor.End = selection.End
			} else if start, end, ok := canvas.StudyRegionSpan(boxes, anchor.Region); ok {
				// A region on a page reads the words actually under it.
				text, e = canvas.StudySlice(text, start, end)
				if e != nil {
					return out, e
				}
				anchor.Start = start
				anchor.End = end
			} else if len(anchor.Region) > 0 {
				text = ""
			}
		}
		units := utf16.Encode([]rune(text))
		// Reserve preview space for later cards. Each can be read independently
		// at this revision, including past the first preview window.
		start := q.TextOffset
		if start > len(units) || (start < len(units) && units[start] >= 0xdc00 && units[start] <= 0xdfff) {
			return out, ErrStudyInvalid
		}
		end := min(len(units), start+budget/(len(q.Objects)-i))
		if end > start && end < len(units) && units[end-1] >= 0xd800 && units[end-1] <= 0xdbff {
			end--
		}
		next := 0
		if end < len(units) {
			next = end
		}
		if anchor.End == 0 {
			anchor.End = len(units)
		}
		text = string(utf16.Decode(units[start:end]))
		budget -= end - start
		anchor.Quote = text
		if len([]rune(anchor.Quote)) > 1500 {
			anchor.Quote = string([]rune(anchor.Quote)[:1500])
		}
		availability := "text"
		if officeStatus != "" {
			availability = officeStatus
		}
		if text == "" && len(anchor.Region) > 0 {
			availability = "vision_required"
		}
		image := ""
		if (o.Type == "pdf" || o.Type == "pdfdoc") || o.Type == "image" {
			if !missingMedia {
				asset, err := l.StudySource(ctx, id, o.Path)
				if err == nil {
					asset.Close()
					image = o.Path
					if strings.TrimSpace(text) == "" {
						availability = "vision_required"
					}
				} else if errors.Is(err, os.ErrNotExist) {
					missingMedia = true
				} else {
					return out, err
				}
			}
			if missingMedia {
				availability = "media_missing"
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
			if clip, ok := l.CachedStudyClip(ctx, id, o.ID, anchor.TimeStartMs, anchor.TimeEndMs); ok {
				text = clip.Text
				image = clip.ImagePath
				availability = clip.Availability
				anchor.Fingerprint = clip.Fingerprint
			}
		}
		out.Sources = append(out.Sources, StudyContextSource{NextTextOffset: next, ID: anchor.ID, Label: o.Title, Kind: o.Type, Availability: availability, Text: text, ImagePath: image, Anchor: anchor})
	}
	if len(q.Selection.StrokeIDs) > 0 {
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
		if len(wanted) > 0 || !canvas.ValidRegion(q.Selection.Region, q.Selection.ObjectID != "") {
			return out, ErrStudyInvalid
		}
		raw, _ := json.Marshal(selected)
		a := StudyAnchor{ID: "selected-ink", WorkspaceID: out.WorkspaceID, SpaceID: owner, ObjectID: q.Selection.ObjectID, Kind: "ink", Region: q.Selection.Region, StrokeIDs: q.Selection.StrokeIDs, Fingerprint: canvas.StudyHash(string(raw))}
		if len(selected) > 0 {
			a.Page = selected[0].Page
		}
		out.Sources = append(out.Sources, StudyContextSource{ID: a.ID, Label: "选中的手写与圈画", Kind: "ink", Availability: "vision_required", Anchor: a})
	}
	if q.IncludeVideo {
		from, to := q.FromMs, q.ToMs
		if to == 0 {
			from = int64(math.Max(0, float64(q.VideoMs-45000)))
			to = q.VideoMs + 15000
		}
		if from < 0 || to <= from || to-from > 180000 || to > 7*24*3600*1000 {
			return out, ErrStudyInvalid
		}
		segments, e := l.Store.Segments(ctx, id, from, to)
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
		fingerprint := canvas.StudyHash(text)
		if clip, ok := l.CachedStudyClip(ctx, id, "lecture", from, to); ok {
			image = clip.ImagePath
			if text == "" {
				text = clip.Text
				availability = clip.Availability
				fingerprint = clip.Fingerprint
			}
		}
		a := StudyAnchor{ID: "lecture-video", WorkspaceID: out.WorkspaceID, SpaceID: owner, ObjectID: "lecture", Kind: "video", TimeStartMs: from, TimeEndMs: to, Fingerprint: fingerprint}
		out.Sources = append(out.Sources, StudyContextSource{ID: a.ID, Label: "当前课程视频的邻近讲解", Kind: "video", Availability: availability, Text: text, ImagePath: image, Anchor: a})
	}
	return out, nil
}
