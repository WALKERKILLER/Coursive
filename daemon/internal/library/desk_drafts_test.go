package library

import (
	"encoding/json"
	"errors"
	"fmt"
	"reflect"
	"testing"
)

func TestDeskDraft20CardsSurvivesEditsAndRepeatedActions(t *testing.T) {
	l, _ := newTestLibrary(t)
	n, e := l.CreateNotebook(t.Context(), "草稿验收", "")
	if e != nil {
		t.Fatal(e)
	}
	ctx := WithNotebook(t.Context(), n.ID)
	d, e := l.StudyCanvas(ctx, n.ID)
	if e != nil {
		t.Fatal(e)
	}
	for i := 0; i < 20; i++ {
		d.Objects = append(d.Objects, StudyObject{ID: fmt.Sprintf("card-%d", i), Type: "text", Layer: "main", W: 320, H: 160, X: float64(i) * 100, Y: 300, Text: "学生原文"})
	}
	d, e = l.NotebookCanvas(ctx, n.ID, &d)
	if e != nil {
		t.Fatal(e)
	}
	proposal := DeskDraft{Base: d.BaseHash, Title: "整理二十张卡"}
	for _, c := range d.Objects {
		x, y := c.X+20, c.Y+500
		proposal.Operations = append(proposal.Operations, DeskOperation{Op: "move", ID: c.ID, X: &x, Y: &y})
	}
	x, y := 14., 54.
	proposal.Operations = append(proposal.Operations, DeskOperation{Op: "add", ID: "outline", X: &x, Y: &y, Layer: "main", Title: "复习提纲"}, DeskOperation{Op: "connect", ID: "edge", From: "outline", To: "card-6"})
	task := "10000000000000000000000000000001"
	discard := "10000000000000000000000000000002"
	for _, target := range []string{discard, task, task} {
		if _, e = l.StageDeskDraft(ctx, n.ID, target, proposal); e != nil {
			t.Fatal(e)
		}
	}
	if _, e = l.DecideDeskDraft(ctx, n.ID, discard, "discarded"); e != nil {
		t.Fatal(e)
	}
	d, e = l.StudyCanvas(ctx, n.ID)
	if e != nil || len(d.Objects) != 20 || d.Objects[0].Y != 300 {
		t.Fatalf("pending stage changed document %v", e)
	}
	for range 2 {
		if _, e = l.DecideDeskDraft(ctx, n.ID, task, "accepted"); e != nil {
			t.Fatal(e)
		}
	}
	d, e = l.StudyCanvas(ctx, n.ID)
	if e != nil || len(d.Objects) != 21 || len(d.Connections) != 1 {
		t.Fatalf("duplicate or missing batch %v", e)
	}
	d.Objects[0].Y = 1000
	d.Objects[1].Text = "学生刚写的批注"
	d.Strokes = append(d.Strokes, StudyStroke{ID: "hand", Layer: "main", Anchor: "outline", Tool: "pen", Width: 2, Points: [][3]float64{{1, 3, .55}, {2, 8, .75}}})
	ink, _ := json.Marshal(d.Strokes)
	d, e = l.NotebookCanvas(ctx, n.ID, &d)
	if e != nil {
		t.Fatal(e)
	}
	state, e := l.DecideDeskDraft(ctx, n.ID, task, "undone")
	if e != nil || len(state.Retained) != 2 {
		t.Fatalf("undo %+v %v", state, e)
	}
	d, e = l.StudyCanvas(ctx, n.ID)
	if e != nil {
		t.Fatal(e)
	}
	if d.Objects[0].Y != 1000 || d.Objects[1].Y != 300 || d.Objects[1].Text != "学生刚写的批注" || len(d.Objects) != 21 || len(d.Connections) != 0 {
		t.Fatal("undo altered later editing")
	}
	after, _ := json.Marshal(d.Strokes)
	if !reflect.DeepEqual(ink, after) {
		t.Fatal("ink changed")
	}
	if _, e = l.DecideDeskDraft(ctx, n.ID, task, "accepted"); !errors.Is(e, ErrStudyConflict) {
		t.Fatal("accepted an undone task", e)
	}
}

func TestUndoAddedNoteAfterReaderRoundTrip(t *testing.T) {
	x, y := 100.0, 200.0
	op := DeskOperation{Op: "add", ID: "demo-note", Layer: "main", X: &x, Y: &y, Title: "随堂题", Text: "单核能否并发？"}
	for _, edited := range []bool{false, true} {
		card := deskNote(op)
		card.PageAspect = .75
		if edited {
			card.Text += "我的回答"
		}
		doc := StudyDocument{Objects: []StudyObject{card}, Layers: []StudyLayer{{ID: "main", Visible: true}}}
		kept, err := undoDeskChanges(&doc, DeskDraft{Operations: []DeskOperation{op}})
		if err != nil || (len(kept) != 0) != edited || (len(doc.Objects) != 0) != edited {
			t.Fatalf("edited=%t remaining=%d retained=%v err=%v", edited, len(doc.Objects), kept, err)
		}
	}
}
