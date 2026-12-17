package canvas

// AttachmentRef is portable. Only the daemon resolves identifiers to files.
type AttachmentRef struct {
	Source     string `json:"source"`
	Name       string `json:"name"`
	Size       int64  `json:"size"`
	Hash       string `json:"sha256,omitempty"`
	Owner      string `json:"owner,omitempty"`
	MaterialID string `json:"materialId,omitempty"`
	LocalOnly  bool   `json:"localOnly,omitempty"`
}
