package canvas

import (
	"encoding/json"
	"net/url"
	"os"
	"regexp"
	"strings"
)

// Conversation history is independent of layout undo; deleting a card retains its recoverable sidecar.
type StudyFocusChip struct {
	ID           string       `json:"id"`
	Kind         string       `json:"kind"`
	Label        string       `json:"label"`
	ObjectID     string       `json:"object_id,omitempty"`
	Path         string       `json:"path,omitempty"`
	Quote        string       `json:"quote,omitempty"`
	Anchor       *StudyAnchor `json:"anchor,omitempty"`
	AttachmentID string       `json:"attachment_id,omitempty"`
}

func ValidTurnFocus(chips []StudyFocusChip) bool {
	if len(chips) > 16 {
		return false
	}
	ids := map[string]bool{}
	for _, chip := range chips {
		if !ValidStudyID(chip.ID) || ids[chip.ID] || len(chip.Label) > 960 || len(chip.Quote) > 16000 {
			return false
		}
		ids[chip.ID] = true
		if chip.Anchor != nil && !ValidStudyAnchor(*chip.Anchor) {
			return false
		}
		switch chip.Kind {
		case "card", "passage":
			if !ValidStudyID(chip.ObjectID) {
				return false
			}
		case "courseware":
			if !ValidMaterialPath(chip.Path, false) || !ValidStudyID(chip.ObjectID) {
				return false
			}
		case "lesson":
			if !ValidStudyID(chip.ObjectID) {
				return false
			}
		case "file":
			if !ValidMaterialPath(chip.Path, false) {
				return false
			}
		case "region":
			if chip.AttachmentID != "" && !ValidStudyID(chip.AttachmentID) {
				return false
			}
		default:
			return false
		}
	}
	return true
}

type StudyTurn struct {
	RefFiles     []AttachmentRef   `json:"files,omitempty"`
	ParentID     string            `json:"parentId,omitempty"`
	AmbientFocus *StudyFocusChip   `json:"ambient_focus,omitempty"`
	Chips        []StudyFocusChip  `json:"chips,omitempty"`
	Attachments  []StudyAttachment `json:"attachments,omitempty"`
	ContextScope string            `json:"context_scope,omitempty"`
	ID           string            `json:"id"`
	Question     string            `json:"question"`
	Answer       string            `json:"answer"`
	Thinking     string            `json:"thinking,omitempty"`
	ThinkingMs   int               `json:"thinking_ms,omitempty"`
	ContextKey   string            `json:"context_key"`
	State        string            `json:"state"`
	Error        string            `json:"error,omitempty"`
	Result       json.RawMessage   `json:"result,omitempty"`
}

// StudyEvidence is one citation the assistant host issued for a passage,
// transcript line or inspected region it read in a run (spec 0027).
type StudyEvidence struct {
	ID       string      `json:"id"`
	SourceID string      `json:"source_id"`
	Kind     string      `json:"kind"`
	Status   string      `json:"status"`
	Label    string      `json:"label,omitempty"`
	Anchor   StudyAnchor `json:"anchor"`
	// CourseSource identifies a passage read through course scope (spec 0029);
	// the app re-reads and revalidates it on click instead of storing its text.
	TeachingRef  string             `json:"teaching_ref,omitempty"`
	CourseSource *StudyCourseSource `json:"course_source,omitempty"`
}

// StudySuggestion is a next step the learner may choose; it runs nothing.
type StudySuggestion struct {
	Kind       string `json:"kind"`
	EvidenceID string `json:"evidence_id,omitempty"`
	Text       string `json:"text,omitempty"`
}

// StudyTurnResult is the part of a turn result the daemon understands.
// Older turns carry only sources and keep loading unchanged.
type StudyTurnResult struct {
	Archived      bool              `json:"archived,omitempty"`
	SchemaVersion int               `json:"schema_version,omitempty"`
	Evidence      []StudyEvidence   `json:"evidence,omitempty"`
	Suggestions   []StudySuggestion `json:"suggestions,omitempty"`
}

func ValidStudyTurnResult(raw json.RawMessage) bool {
	if len(raw) == 0 || string(raw) == "null" {
		return true
	}
	var r StudyTurnResult
	if json.Unmarshal(raw, &r) != nil || r.SchemaVersion < 0 || r.SchemaVersion > 2 || len(r.Suggestions) > 2 {
		return false
	}
	if len(r.Evidence) > 120 || len(r.Evidence) > 24 && !r.Archived {
		return false
	}
	issued := map[string]bool{}
	for _, e := range r.Evidence {
		if !studyEvidenceID.MatchString(e.ID) || issued[e.ID] || len(e.SourceID) > 120 || len(e.Label) > 400 || !ValidStudyAnchor(e.Anchor) ||
			(e.CourseSource != nil && (e.CourseSource.Text != "" || !validStudyCourseSource(*e.CourseSource))) {
			return false
		}
		if e.TeachingRef != "" {
			u, err := url.Parse(e.TeachingRef)
			if err != nil || len(e.TeachingRef) > 8192 || u.Scheme != "coursive" || u.User != nil || u.Query().Get("v") != "1" {
				return false
			}
			ids := strings.Split(strings.TrimPrefix(u.Path, "/"), "/")
			if ids[0] != e.Anchor.SourceLectureID || !ValidStudyID(ids[0]) {
				return false
			}
			switch u.Host {
			case "lecture", "courseware":
				if len(ids) != 1 {
					return false
				}
			case "slide":
				if len(ids) != 2 {
					return false
				}
			default:
				return false
			}
		}
		issued[e.ID] = true
		switch e.Kind {
		case "exact_text", "timestamped_transcript", "visual_observation":
		default:
			return false
		}
		switch e.Status {
		case "verified", "stale", "unavailable":
		default:
			return false
		}
	}
	for _, s := range r.Suggestions {
		switch {
		case s.Kind == "open_source" && issued[s.EvidenceID] && s.Text == "":
		case s.Kind == "ask_followup" && s.EvidenceID == "" && s.Text != "" && len(s.Text) <= 600:
		default:
			return false
		}
	}
	return true
}

var (
	studyEvidenceID = regexp.MustCompile(`^e[0-9]{1,3}$`)
)

type StudyConversation struct {
	TurnOrder        []string            `json:"turnOrder,omitempty"`
	ActiveLeafID     string              `json:"activeLeafId,omitempty"`
	Inactive         []StudyTurn         `json:"inactiveTurns,omitempty"`
	ContextScope     string              `json:"context_scope,omitempty"`
	DraftAttachments []StudyAttachment   `json:"draft_attachments,omitempty"`
	Version          int                 `json:"version"`
	Revision         int64               `json:"revision"`
	ID               string              `json:"id"`
	Draft            string              `json:"draft"`
	Query            StudyContextRequest `json:"query"`
	AllowImages      bool                `json:"allow_images"`
	Turns            []StudyTurn         `json:"turns"`
}

func ReadStudyConversation(root *os.Root, name, id string) (StudyConversation, error) {
	out := StudyConversation{Version: 1, ID: id, Turns: []StudyTurn{}}
	b, e := root.ReadFile(name)
	if os.IsNotExist(e) {
		return out, nil
	}
	if e != nil {
		return out, e
	}
	if len(b) > 4<<20 {
		return out, ErrStudyLimit
	}
	e = json.Unmarshal(b, &out)
	if out.ContextScope == "" {
		out.ContextScope = "selected"
	}
	return out, e
}
