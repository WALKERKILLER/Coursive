package canvas

import (
	"context"
	"encoding/json"
	"errors"
	"os"
	"path"
	"strings"
	"unicode/utf16"
)

// Text spans are half-open UTF-16 offsets in the indexed representation.
// Page=0 deliberately means excerpt, not an inferred original page.
type StudyCourseSource struct {
	VideoPath      string `json:"video_path,omitempty"`
	ID             string `json:"id"`
	Path           string `json:"path"`
	LectureID      string `json:"lecture_id"`
	Lecture        string `json:"lecture"`
	Label          string `json:"label"`
	Kind           string `json:"kind"`
	Availability   string `json:"availability"`
	Representation string `json:"representation"`
	OffsetUnit     string `json:"offset_unit"`
	Offset         int    `json:"offset"`
	End            int    `json:"end"`
	NextOffset     int    `json:"next_offset,omitempty"`
	Fingerprint    string `json:"fingerprint,omitempty"`
	Snippet        string `json:"snippet,omitempty"`
	Text           string `json:"text,omitempty"`
	Page           int    `json:"page,omitempty"`
	TimeStartMs    int64  `json:"time_start_ms,omitempty"`
	TimeEndMs      int64  `json:"time_end_ms,omitempty"`
}

type StudySourceRead struct {
	Source StudyCourseSource `json:"source"`
	Offset int               `json:"offset"`
	Limit  int               `json:"limit"`
}

func TextUnits(s string) int {
	n := 0
	for _, r := range s {
		n += utf16.RuneLen(r)
	}
	return n
}

func UTF16Range(text string, start, limit int) (string, int, int, error) {
	units := utf16.Encode([]rune(text))
	split := func(i int) bool { return i < len(units) && units[i] >= 0xdc00 && units[i] <= 0xdfff }
	if start < 0 || start > len(units) || split(start) || limit < 0 {
		return "", 0, 0, ErrStudyInvalid
	}
	end := start + min(len(units)-start, limit)
	if split(end) {
		end--
	}
	if end == start && start < len(units) {
		return "", 0, 0, ErrStudyInvalid
	}
	return string(utf16.Decode(units[start:end])), end, len(units), nil
}

func CatalogStudySource(it CatalogItem) StudyCourseSource {
	return StudyCourseSource{ID: StudyHash(it.Path), Path: it.Path, LectureID: it.LectureID, Lecture: it.Lecture, Label: it.Name, Kind: it.FileType, Availability: "unparsed", OffsetUnit: "utf16"}
}

const StudySourceByteLimit = 32 << 20

func ReadBoundedStudyFile(ctx context.Context, root *os.Root, rel string) ([]byte, error) {
	if path.Clean(rel) != rel {
		return nil, ErrStudyInvalid
	}
	f, e := CourseFileOpen(root, rel)
	if errors.Is(e, os.ErrNotExist) {
		return nil, ErrStudyInvalid
	}
	if e != nil {
		return nil, e
	}
	defer f.Close()
	return ReadMaterialBytes(ctx, f, StudySourceByteLimit)
}

// Conversations may retain stale evidence; shape is validated on save and the
// actual file is revalidated on click. Never reject history just for aging.
func ValidateStudyCitations(raw json.RawMessage) error {
	if len(raw) == 0 {
		return nil
	}
	var result struct {
		Citations []struct {
			ID     string            `json:"id"`
			Number int               `json:"number"`
			Label  string            `json:"label"`
			Source StudyCourseSource `json:"source"`
		} `json:"citations"`
	}
	if json.Unmarshal(raw, &result) != nil {
		return ErrStudyInvalid
	}
	if len(result.Citations) > 20 {
		return ErrStudyLimit
	}
	seen := map[string]bool{}
	for _, c := range result.Citations {
		if !ValidStudyID(c.ID) || seen[c.ID] || c.Number < 1 || len(c.Label) > 2000 || !validStudyCourseSource(c.Source) {
			return ErrStudyInvalid
		}
		seen[c.ID] = true
	}
	return nil
}

func validStudyCourseSource(s StudyCourseSource) bool {
	return len(s.Fingerprint) == 64 && s.OffsetUnit == "utf16" && s.Offset >= 0 && s.End > s.Offset && s.End-s.Offset <= 12000 && (s.Text == "" || TextUnits(s.Text) == s.End-s.Offset) &&
		s.Path != "" && path.Clean(s.Path) == s.Path && !strings.HasPrefix(s.Path, "/") && !strings.HasPrefix(s.Path, "../")
}
