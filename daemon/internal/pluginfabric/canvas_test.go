package pluginfabric

import (
	"encoding/json"
	"errors"
	"math"
	"strings"
	"testing"
)

// canvasObject is a valid object the tests vary one field of.
func canvasObject() CanvasObject {
	return CanvasObject{
		ID:            "obj-1",
		Type:          "review-lab.card",
		SchemaVersion: CanvasSchemaVersion,
		Geometry:      CanvasGeometry{X: 40, Y: 60, W: 320, H: 240},
		Content: CanvasContent{
			Title: "符号解释",
			Text:  "先展开定义，再代入。",
			Data:  map[string]any{"steps": 3},
		},
		SourceAnchors:     []CanvasAnchor{{Kind: AnchorLecture, LectureID: "lecture-1", StartMs: 12_000, EndMs: 34_000}},
		CreatedBy:         CanvasOrigin{PluginID: "review-lab", PluginVersion: "1.0.0"},
		Revision:          1,
		InteractionPolicy: CanvasInteractionPolicy{Mode: CanvasMove},
	}
}

func TestCanvasObjectAcceptsEveryAnchorKind(t *testing.T) {
	cases := map[string]CanvasAnchor{
		"lecture interval": {Kind: AnchorLecture, LectureID: "lecture-1", StartMs: 0, EndMs: 90_000},
		"lecture from":     {Kind: AnchorLecture, LectureID: "lecture-1"},
		"pdf page":         {Kind: AnchorPDF, File: "第 2 讲/讲义.pdf", Page: 3},
		"pdf range":        {Kind: AnchorPDF, File: "第 2 讲/讲义.pdf", Page: 3, PageEnd: 5},
		"courseware file":  {Kind: AnchorCourseware, File: "第 2 讲/课件.pptx"},
		"transcript":       {Kind: AnchorTranscript, LectureID: "lecture-1", StartMs: 12_000, EndMs: 20_000, Text: "所以这里用的是链式法则。"},
		"handwriting":      {Kind: AnchorStroke, LectureID: "lecture-1", StrokeIDs: []string{"stroke-1", "stroke-2"}},
	}
	for name, anchor := range cases {
		t.Run(name, func(t *testing.T) {
			o := canvasObject()
			o.SourceAnchors = []CanvasAnchor{anchor}
			if err := o.Validate(); err != nil {
				t.Fatalf("Validate: %v", err)
			}
		})
	}
}

func TestCanvasObjectReportsEveryDefect(t *testing.T) {
	cases := []struct {
		name   string
		change func(*CanvasObject)
		code   string
		path   string
	}{
		{"missing id", func(o *CanvasObject) { o.ID = "" }, "id-missing", "id"},
		{"id with a path", func(o *CanvasObject) { o.ID = "a/b" }, "id-invalid", "id"},
		{"missing type", func(o *CanvasObject) { o.Type = "" }, "type-missing", "type"},
		{"unqualified type", func(o *CanvasObject) { o.Type = "card" }, "type-invalid", "type"},
		{"missing schema version", func(o *CanvasObject) { o.SchemaVersion = 0 }, "schema-missing", "schemaVersion"},
		{"newer schema version", func(o *CanvasObject) { o.SchemaVersion = 2 }, "schema-unsupported", "schemaVersion"},
		{"tiny width", func(o *CanvasObject) { o.Geometry.W = 4 }, "geometry-invalid", "geometry.w"},
		{"unbounded height", func(o *CanvasObject) { o.Geometry.H = CanvasMaxCoordinate * 2 }, "geometry-invalid", "geometry.h"},
		{"nan coordinate", func(o *CanvasObject) { o.Geometry.X = math.NaN() }, "geometry-invalid", "geometry.x"},
		{"rotation out of range", func(o *CanvasObject) { o.Geometry.Rotation = 4 }, "geometry-invalid", "geometry.rotation"},
		{"missing title", func(o *CanvasObject) { o.Content.Title = " " }, "content-invalid", "content.title"},
		{"text too large", func(o *CanvasObject) { o.Content.Text = strings.Repeat("字", CanvasMaxText) }, "content-invalid", "content.text"},
		{"data too large", func(o *CanvasObject) { o.Content.Data = map[string]any{"blob": strings.Repeat("x", CanvasMaxData)} }, "content-invalid", "content.data"},
		{"missing plugin", func(o *CanvasObject) { o.CreatedBy.PluginID = "" }, "origin-missing", "createdBy.pluginId"},
		{"plugin version", func(o *CanvasObject) { o.CreatedBy.PluginVersion = "1.0" }, "origin-invalid", "createdBy.pluginVersion"},
		{"revision zero", func(o *CanvasObject) { o.Revision = 0 }, "revision-invalid", "revision"},
		{"missing interaction mode", func(o *CanvasObject) { o.InteractionPolicy.Mode = "" }, "interaction-missing", "interactionPolicy.mode"},
		{"unknown interaction mode", func(o *CanvasObject) { o.InteractionPolicy.Mode = "drag" }, "interaction-invalid", "interactionPolicy.mode"},
		{"stylus on a fixed object", func(o *CanvasObject) {
			o.InteractionPolicy = CanvasInteractionPolicy{Mode: CanvasFixed, StylusHitTest: true}
		}, "interaction-invalid", "interactionPolicy.stylusHitTest"},
		{"unknown anchor kind", func(o *CanvasObject) {
			o.SourceAnchors = []CanvasAnchor{{Kind: "slide"}}
		}, "anchor-kind", "sourceAnchors[0].kind"},
		{"lecture without an id", func(o *CanvasObject) {
			o.SourceAnchors = []CanvasAnchor{{Kind: AnchorLecture, StartMs: 1, EndMs: 2}}
		}, "anchor-invalid", "sourceAnchors[0].lectureId"},
		{"inverted lecture interval", func(o *CanvasObject) {
			o.SourceAnchors = []CanvasAnchor{{Kind: AnchorLecture, LectureID: "lecture-1", StartMs: 9_000, EndMs: 1_000}}
		}, "anchor-invalid", "sourceAnchors[0].startMs"},
		{"lecture interval past the bound", func(o *CanvasObject) {
			o.SourceAnchors = []CanvasAnchor{{Kind: AnchorLecture, LectureID: "lecture-1", EndMs: CanvasMaxLectureMs + 1}}
		}, "anchor-invalid", "sourceAnchors[0].startMs"},
		{"pdf page zero", func(o *CanvasObject) {
			o.SourceAnchors = []CanvasAnchor{{Kind: AnchorPDF, File: "讲义.pdf"}}
		}, "anchor-invalid", "sourceAnchors[0].page"},
		{"pdf range backwards", func(o *CanvasObject) {
			o.SourceAnchors = []CanvasAnchor{{Kind: AnchorPDF, File: "讲义.pdf", Page: 5, PageEnd: 3}}
		}, "anchor-invalid", "sourceAnchors[0].pageEnd"},
		{"pdf outside the course folder", func(o *CanvasObject) {
			o.SourceAnchors = []CanvasAnchor{{Kind: AnchorPDF, File: "../讲义.pdf", Page: 1}}
		}, "anchor-invalid", "sourceAnchors[0].file"},
		{"courseware with a page", func(o *CanvasObject) {
			o.SourceAnchors = []CanvasAnchor{{Kind: AnchorCourseware, File: "课件.pptx", Page: 2}}
		}, "anchor-invalid", "sourceAnchors[0].page"},
		{"transcript without text", func(o *CanvasObject) {
			o.SourceAnchors = []CanvasAnchor{{Kind: AnchorTranscript, LectureID: "lecture-1", StartMs: 1_000, EndMs: 2_000}}
		}, "anchor-invalid", "sourceAnchors[0].text"},
		{"transcript of no length", func(o *CanvasObject) {
			o.SourceAnchors = []CanvasAnchor{{Kind: AnchorTranscript, LectureID: "lecture-1", StartMs: 2_000, EndMs: 2_000, Text: "嗯"}}
		}, "anchor-invalid", "sourceAnchors[0].startMs"},
		{"handwriting without strokes", func(o *CanvasObject) {
			o.SourceAnchors = []CanvasAnchor{{Kind: AnchorStroke}}
		}, "anchor-invalid", "sourceAnchors[0].strokeIds"},
		{"anchor from another kind", func(o *CanvasObject) {
			o.SourceAnchors = []CanvasAnchor{{Kind: AnchorLecture, LectureID: "lecture-1", File: "讲义.pdf"}}
		}, "anchor-invalid", "sourceAnchors[0].file"},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			o := canvasObject()
			c.change(&o)
			err := o.Validate()
			if err == nil {
				t.Fatal("Validate accepted an invalid object")
			}
			if got := Code(err); got != c.code {
				t.Fatalf("code %q, want %q (%v)", got, c.code, err)
			}
			var problems *Error
			if !errors.As(err, &problems) {
				t.Fatalf("error %T is not a diagnosable problem list", err)
			}
			if !strings.Contains(err.Error(), c.path) {
				t.Fatalf("message %q does not name %q", err, c.path)
			}
		})
	}
}

func TestCanvasObjectValidateAcceptsTheContractShape(t *testing.T) {
	// The JSON names are the contract spec 0032 publishes; decoding a literal
	// fails if a field is renamed.
	raw := `{
		"id": "obj-1", "type": "review-lab.card", "schemaVersion": 1,
		"geometry": {"x": 40, "y": 60, "w": 320, "h": 240},
		"content": {"title": "符号解释", "text": "先展开定义。", "data": {"steps": 3}},
		"sourceAnchors": [{"kind": "pdf", "file": "讲义.pdf", "page": 3, "pageEnd": 5}],
		"createdBy": {"pluginId": "review-lab", "pluginVersion": "1.0.0"},
		"revision": 2,
		"interactionPolicy": {"mode": "move", "stylusHitTest": true}
	}`
	var o CanvasObject
	if err := json.Unmarshal([]byte(raw), &o); err != nil {
		t.Fatalf("Unmarshal: %v", err)
	}
	if err := o.Validate(); err != nil {
		t.Fatalf("Validate: %v", err)
	}
	if o.Geometry.W != 320 || o.SourceAnchors[0].PageEnd != 5 || o.Content.Data["steps"] != float64(3) {
		t.Fatalf("decoded %+v", o)
	}
	if !o.InteractionPolicy.StylusHitTest || o.CreatedBy.PluginID != "review-lab" || o.Revision != 2 {
		t.Fatalf("decoded %+v", o)
	}
}
