package canvas

import (
	"bytes"
	"encoding/json"
	"os"
)

const StudyAttachmentLimit = 3 << 20

const StudySelectionMetadataLimit = 2 << 20

// Selection is frozen before the sidebar changes the canvas viewport. Sources
// describe provenance, never authority to read arbitrary files.
type StudySnapshotSelection struct {
	Bounds  []float64     `json:"bounds"`
	Polygon [][]float64   `json:"polygon,omitempty"`
	Sources []StudyAnchor `json:"sources"`
}

type StudyAttachment struct {
	ID        string                 `json:"id"`
	Resource  string                 `json:"resource"`
	SHA256    string                 `json:"sha256"`
	MimeType  string                 `json:"mime_type"`
	Width     int                    `json:"width"`
	Height    int                    `json:"height"`
	Selection StudySnapshotSelection `json:"selection"`
}

func ReadStudyAttachment(root *os.Root, dir, id string) (StudyAttachment, []byte, error) {
	var a StudyAttachment
	if !ValidStudyID(id) {
		return a, nil, ErrStudyInvalid
	}
	base := dir + "/study-assets/attachments/" + id
	if CheckedStudyDir(root, dir+"/study-assets/attachments", false) != nil {
		return a, nil, ErrStudyInvalid
	}
	for _, name := range []string{base + ".json", base + ".png"} {
		st, e := root.Lstat(name)
		if e != nil || !st.Mode().IsRegular() || st.Size() > StudyAttachmentLimit {
			return a, nil, ErrStudyInvalid
		}
	}
	meta, e := root.ReadFile(base + ".json")
	if e != nil {
		return a, nil, e
	}
	if json.Unmarshal(meta, &a) != nil || a.ID != id || a.Resource != base+".png" {
		return a, nil, ErrStudyInvalid
	}
	b, e := root.ReadFile(a.Resource)
	if e != nil {
		return a, nil, e
	}
	if StudyHash(string(b)) != a.SHA256 {
		return a, nil, ErrStudyConflict
	}
	return a, b, nil
}

func ValidateStudyAttachments(root *os.Root, dir string, attachments []StudyAttachment) error {
	if len(attachments) > 2 {
		return ErrStudyLimit
	}
	seen := map[string]bool{}
	for _, a := range attachments {
		actual, _, e := ReadStudyAttachment(root, dir, a.ID)
		if e != nil {
			return e
		}
		left, _ := json.Marshal(actual)
		right, _ := json.Marshal(a)
		if seen[a.ID] || !bytes.Equal(left, right) {
			return ErrStudyInvalid
		}
		seen[a.ID] = true
	}
	return nil
}
