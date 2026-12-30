package pluginfabric

// The versioned CanvasObject a plugin writes to a study canvas. The canvas
// owns storage, input and undo; this file only validates the stored shape. Its
// bounds mirror the study canvas document limits (docs/study-canvas.md).
//
// Contract: docs/specs/0032-ui-extension-protocol.md (Canvas plugin objects).

import (
	"encoding/json"
	"fmt"
	"math"
	"regexp"
	"strings"
	"unicode/utf8"
)

const (
	// CanvasSchemaVersion is the object shape this build reads and writes.
	CanvasSchemaVersion = 1

	// CanvasMaxText caps content text, in bytes, as the study canvas does.
	CanvasMaxText = 800_000
	// CanvasMaxData caps the encoded structured content of one object.
	CanvasMaxData = 256 << 10
	// CanvasMaxAnchors caps the source anchors of one object.
	CanvasMaxAnchors = 32
	// CanvasMaxCoordinate bounds a geometry value, as the study canvas does.
	CanvasMaxCoordinate = 1e9
	// CanvasMinSize and CanvasMaxSize bound an object's width and height.
	CanvasMinSize = 24
	CanvasMaxSize = 100_000
	// CanvasMaxLectureMs bounds a lecture interval or transcript segment.
	CanvasMaxLectureMs int64 = 7 * 24 * 3600 * 1000
	// CanvasMaxPages bounds a PDF page range, as the PDF reader does.
	CanvasMaxPages = 5000
	// CanvasMaxStrokes caps the handwriting strokes one anchor names.
	CanvasMaxStrokes = 500
)

var (
	// canvasIDRE matches an object, lecture or stroke id.
	canvasIDRE = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9._:-]{0,99}$`)
	// canvasTypeRE matches a namespaced object type such as review-lab.card.
	canvasTypeRE = regexp.MustCompile(`^[a-z][a-z0-9-]{0,31}(?:\.[a-z][a-z0-9-]{0,31})+$`)
)

// CanvasAnchorKind is the material an object came from.
type CanvasAnchorKind string

// The anchor kinds of spec 0032.
const (
	// AnchorLecture is a lecture interval, in milliseconds.
	AnchorLecture CanvasAnchorKind = "lecture"
	// AnchorPDF is a page or page range of a PDF courseware file.
	AnchorPDF CanvasAnchorKind = "pdf"
	// AnchorCourseware is a courseware file in the course folder.
	AnchorCourseware CanvasAnchorKind = "courseware"
	// AnchorTranscript is a transcript segment, in milliseconds.
	AnchorTranscript CanvasAnchorKind = "transcript"
	// AnchorStroke is a set of handwriting strokes.
	AnchorStroke CanvasAnchorKind = "stroke"
)

// CanvasAnchor points at the material an object came from. Only the fields its
// kind uses may be set: a field belonging to another kind is a diagnostic, so a
// wrong anchor cannot look right.
type CanvasAnchor struct {
	Selection json.RawMessage  `json:"selection,omitempty"`
	Kind      CanvasAnchorKind `json:"kind"`
	// LectureID is the lecture of a lecture interval, transcript segment or
	// stroke set.
	LectureID string `json:"lectureId,omitempty"`
	// StartMs and EndMs bound a lecture interval; a transcript segment needs
	// both and a nonzero length.
	StartMs int64 `json:"startMs,omitempty"`
	EndMs   int64 `json:"endMs,omitempty"`
	// File is a courseware path relative to the course folder. Page and PageEnd
	// bound a PDF page or page range.
	File    string `json:"file,omitempty"`
	Page    int    `json:"page,omitempty"`
	PageEnd int    `json:"pageEnd,omitempty"`
	// Text is the transcript text the object quotes.
	Text string `json:"text,omitempty"`
	// StrokeIDs are the handwriting strokes the object refers to.
	StrokeIDs []string `json:"strokeIds,omitempty"`
}

// CanvasGeometry is where an object sits on the canvas, in canvas units.
type CanvasGeometry struct {
	X float64 `json:"x"`
	Y float64 `json:"y"`
	W float64 `json:"w"`
	H float64 `json:"h"`
	// Rotation is quarter turns clockwise, 0–3, for media that can be rotated.
	Rotation int `json:"rotation,omitempty"`
}

// CanvasContent is what the object shows. The host renders Title and Text in the
// fallback and never interprets Data; only the owning plugin's renderer does.
type CanvasContent struct {
	Title string         `json:"title"`
	Text  string         `json:"text,omitempty"`
	Data  map[string]any `json:"data,omitempty"`
}

// CanvasOrigin is who wrote the object.
type CanvasOrigin struct {
	PluginID      string `json:"pluginId"`
	PluginVersion string `json:"pluginVersion,omitempty"`
}

// CanvasInteractionMode is how much input an object accepts. An overlay never
// takes stylus hit-testing unless the user switched tools (spec 0032).
type CanvasInteractionMode string

// The interaction modes a plugin may ask for.
const (
	// CanvasFixed accepts no pointer or stylus interaction.
	CanvasFixed CanvasInteractionMode = "fixed"
	// CanvasSelect can be selected but not moved.
	CanvasSelect CanvasInteractionMode = "select"
	// CanvasMove can be selected and moved.
	CanvasMove CanvasInteractionMode = "move"
	// CanvasEdit can be moved and its content edited through the plugin.
	CanvasEdit CanvasInteractionMode = "edit"
)

// CanvasInteractionPolicy is how the object reacts to input.
type CanvasInteractionPolicy struct {
	Mode CanvasInteractionMode `json:"mode"`
	// StylusHitTest lets a stylus stroke start on the object instead of the
	// layer below. A fixed object never takes one.
	StylusHitTest bool `json:"stylusHitTest,omitempty"`
}

// CanvasObject is one persistent plugin object on the canvas. It is the only
// shape plugin output is stored in; a plugin extends the canvas through tools,
// renderers, actions, overlays and edges, never with a document of its own.
type CanvasObject struct {
	SRS               *SRS                    `json:"srs,omitempty"`
	ID                string                  `json:"id"`
	Type              string                  `json:"type"`
	SchemaVersion     int                     `json:"schemaVersion"`
	Geometry          CanvasGeometry          `json:"geometry"`
	Content           CanvasContent           `json:"content"`
	SourceAnchors     []CanvasAnchor          `json:"sourceAnchors,omitempty"`
	CreatedBy         CanvasOrigin            `json:"createdBy"`
	Revision          int64                   `json:"revision"`
	InteractionPolicy CanvasInteractionPolicy `json:"interactionPolicy"`
}

// Validate reports every problem in the object; it returns nil when the object
// may be committed.
func (o CanvasObject) Validate() error {
	p := &problems{}
	if !o.SRS.Valid() {
		p.add("srs-invalid", "srs", "复习状态无效")
	}
	switch {
	case o.ID == "":
		p.add("id-missing", "id", "缺少对象 id")
	case !canvasIDRE.MatchString(o.ID):
		p.add("id-invalid", "id", "对象 id %q 无效：应以字母或数字开头，只含字母、数字和 . _ : -，最长 100 字符", o.ID)
	}
	switch {
	case o.Type == "":
		p.add("type-missing", "type", "缺少对象类型")
	case !canvasTypeRE.MatchString(o.Type):
		p.add("type-invalid", "type", "对象类型 %q 应为带命名空间的小写标识，例如 review-lab.card", o.Type)
	}
	switch {
	case o.SchemaVersion == 0:
		p.add("schema-missing", "schemaVersion", "缺少 schemaVersion")
	case o.SchemaVersion < 0 || o.SchemaVersion > CanvasSchemaVersion:
		p.add("schema-unsupported", "schemaVersion", "对象版本 %d 不受支持：本版本读取 1–%d，请更新应用",
			o.SchemaVersion, CanvasSchemaVersion)
	}

	g := o.Geometry
	for _, axis := range []struct {
		name      string
		v, lo, hi float64
	}{
		{"x", g.X, -CanvasMaxCoordinate, CanvasMaxCoordinate},
		{"y", g.Y, -CanvasMaxCoordinate, CanvasMaxCoordinate},
		{"w", g.W, CanvasMinSize, CanvasMaxSize},
		{"h", g.H, CanvasMinSize, CanvasMaxSize},
	} {
		if math.IsNaN(axis.v) || math.IsInf(axis.v, 0) || axis.v < axis.lo || axis.v > axis.hi {
			p.add("geometry-invalid", "geometry."+axis.name, "geometry.%s 应在 %g 到 %g 之间",
				axis.name, axis.lo, axis.hi)
		}
	}
	if g.Rotation < 0 || g.Rotation > 3 {
		p.add("geometry-invalid", "geometry.rotation", "geometry.rotation 应为 0–3 个四分之一圈")
	}

	switch {
	case strings.TrimSpace(o.Content.Title) == "":
		p.add("content-invalid", "content.title", "缺少标题：缺失插件的降级视图需要标题")
	case utf8.RuneCountInString(o.Content.Title) > 240:
		p.add("content-invalid", "content.title", "标题不应超过 240 字")
	}
	if !utf8.ValidString(o.Content.Text) {
		p.add("content-invalid", "content.text", "文字应为有效的 UTF-8")
	} else if len(o.Content.Text) > CanvasMaxText {
		p.add("content-invalid", "content.text", "文字不应超过 %d 字节", CanvasMaxText)
	}
	if len(o.Content.Data) > 0 {
		if b, err := json.Marshal(o.Content.Data); err != nil {
			p.add("content-invalid", "content.data", "结构化内容无法序列化为 JSON")
		} else if len(b) > CanvasMaxData {
			p.add("content-invalid", "content.data", "结构化内容不应超过 %d 字节", CanvasMaxData)
		}
	}

	switch {
	case o.CreatedBy.PluginID == "":
		p.add("origin-missing", "createdBy.pluginId", "缺少 createdBy.pluginId")
	case !idRE.MatchString(o.CreatedBy.PluginID):
		p.add("origin-invalid", "createdBy.pluginId", "插件 id %q 无效", o.CreatedBy.PluginID)
	}
	if v := o.CreatedBy.PluginVersion; v != "" && !manifestVersionRE.MatchString(v) {
		p.add("origin-invalid", "createdBy.pluginVersion", "插件版本 %q 应为 semver，例如 1.0.0", v)
	}

	if o.Revision < 1 {
		p.add("revision-invalid", "revision", "对象 revision 从 1 开始")
	}

	switch o.InteractionPolicy.Mode {
	case CanvasFixed, CanvasSelect, CanvasMove, CanvasEdit:
	case "":
		p.add("interaction-missing", "interactionPolicy.mode", "缺少 interactionPolicy.mode")
	default:
		p.add("interaction-invalid", "interactionPolicy.mode",
			"未知的交互模式 %q：应为 fixed、select、move 或 edit", o.InteractionPolicy.Mode)
	}
	if o.InteractionPolicy.StylusHitTest && o.InteractionPolicy.Mode == CanvasFixed {
		p.add("interaction-invalid", "interactionPolicy.stylusHitTest", "fixed 对象不接受触控笔命中")
	}

	if len(o.SourceAnchors) > CanvasMaxAnchors {
		p.add("anchor-limit", "sourceAnchors", "来源锚点不应超过 %d 个", CanvasMaxAnchors)
	}
	for i, a := range o.SourceAnchors {
		validateCanvasAnchor(a, fmt.Sprintf("sourceAnchors[%d]", i), p)
	}
	if len(p.list) > 0 {
		return &Error{Subject: canvasSubject(), Problems: p.list}
	}
	return nil
}

func canvasSubject() string {
	return fmt.Sprintf("画布对象不符合 coursive/canvas-object@%d", CanvasSchemaVersion)
}

func validateCanvasAnchor(a CanvasAnchor, at string, p *problems) {
	// set maps a field name to whether the anchor uses it, so a field that
	// belongs to another kind is reported rather than silently ignored.
	set := map[string]bool{
		"lectureId": a.LectureID != "",
		"startMs":   a.StartMs != 0,
		"endMs":     a.EndMs != 0,
		"file":      a.File != "",
		"page":      a.Page != 0,
		"pageEnd":   a.PageEnd != 0,
		"text":      a.Text != "",
		"strokeIds": len(a.StrokeIDs) > 0,
	}
	reject := func(names ...string) {
		for _, name := range names {
			if set[name] {
				p.add("anchor-invalid", at+"."+name, "%s 锚点不使用 %s", a.Kind, name)
			}
		}
	}
	span := func(minLength int64) {
		if a.StartMs < 0 || a.EndMs < a.StartMs || a.EndMs > CanvasMaxLectureMs || a.EndMs-a.StartMs < minLength {
			p.add("anchor-invalid", at+".startMs", "时间区间应为 0 ≤ startMs ≤ endMs ≤ %d 毫秒", CanvasMaxLectureMs)
		}
	}

	if len(a.Selection) > 0 && a.Kind != "selection" {
		p.add("anchor-invalid", at+".selection", "只有选区锚点可以携带选区")
	}
	switch a.Kind {
	case "selection":
		reject("lectureId", "startMs", "endMs", "file", "page", "pageEnd", "strokeIds")
		if _, err := ParseSelection(a.Selection); err != nil || len([]rune(a.Text)) > 8192 {
			p.add("anchor-invalid", at+".selection", "选区锚点无效")
		}
	case AnchorLecture:
		if !canvasIDRE.MatchString(a.LectureID) {
			p.add("anchor-invalid", at+".lectureId", "课程视频锚点需要有效的 lectureId")
		}
		span(0)
		reject("file", "page", "pageEnd", "text", "strokeIds")
	case AnchorTranscript:
		if !canvasIDRE.MatchString(a.LectureID) {
			p.add("anchor-invalid", at+".lectureId", "字幕锚点需要有效的 lectureId")
		}
		span(1)
		if strings.TrimSpace(a.Text) == "" {
			p.add("anchor-invalid", at+".text", "字幕锚点需要该句的文字")
		} else if utf8.RuneCountInString(a.Text) > 8000 {
			p.add("anchor-invalid", at+".text", "字幕文字不应超过 8000 字")
		}
		reject("file", "page", "pageEnd", "strokeIds")
	case AnchorPDF:
		if !validCanvasPath(a.File) {
			p.add("anchor-invalid", at+".file", "PDF 锚点需要课程文件夹内的相对路径")
		}
		if a.Page < 1 || a.Page > CanvasMaxPages {
			p.add("anchor-invalid", at+".page", "PDF 页码从 1 开始，不超过 %d", CanvasMaxPages)
		}
		if a.PageEnd != 0 && (a.PageEnd < a.Page || a.PageEnd > CanvasMaxPages) {
			p.add("anchor-invalid", at+".pageEnd", "PDF 结束页应不小于起始页且不超过 %d", CanvasMaxPages)
		}
		reject("lectureId", "startMs", "endMs", "text", "strokeIds")
	case AnchorCourseware:
		if !validCanvasPath(a.File) {
			p.add("anchor-invalid", at+".file", "课件锚点需要课程文件夹内的相对路径")
		}
		reject("lectureId", "startMs", "endMs", "page", "pageEnd", "text", "strokeIds")
	case AnchorStroke:
		if a.LectureID != "" && !canvasIDRE.MatchString(a.LectureID) {
			p.add("anchor-invalid", at+".lectureId", "lectureId %q 无效", a.LectureID)
		}
		switch {
		case len(a.StrokeIDs) == 0:
			p.add("anchor-invalid", at+".strokeIds", "笔迹锚点需要至少一笔")
		case len(a.StrokeIDs) > CanvasMaxStrokes:
			p.add("anchor-invalid", at+".strokeIds", "笔迹锚点不应超过 %d 笔", CanvasMaxStrokes)
		}
		for i, id := range a.StrokeIDs {
			if !canvasIDRE.MatchString(id) {
				p.add("anchor-invalid", fmt.Sprintf("%s.strokeIds[%d]", at, i), "笔迹 id %q 无效", id)
			}
		}
		reject("file", "page", "pageEnd", "startMs", "endMs", "text")
	default:
		p.add("anchor-kind", at+".kind", "未知的来源锚点类型 %q：应为 lecture、pdf、courseware、transcript 或 stroke", a.Kind)
	}
}

// validCanvasPath reports whether p is a relative path inside the course folder.
func validCanvasPath(p string) bool {
	if p == "" || len(p) > 512 || strings.HasPrefix(p, "/") || strings.ContainsAny(p, "\\\x00") {
		return false
	}
	for _, segment := range strings.Split(p, "/") {
		if segment == "" || segment == "." || segment == ".." {
			return false
		}
	}
	return true
}
