package canvas

// CatalogItem identifies a local file without relocating it or reading its body.
type CatalogItem struct {
	Path      string `json:"path"`
	Name      string `json:"name"`
	CourseID  string `json:"course_id"`
	Course    string `json:"course"`
	LectureID string `json:"lecture_id,omitempty"`
	Lecture   string `json:"lecture,omitempty"`
	Pinned    bool   `json:"pinned"`
	CanvasID  string `json:"canvas_id,omitempty"`
	NoteID    string `json:"note_id,omitempty"`
	Category  string `json:"category"`
	FileType  string `json:"file_type"`
	Bytes     int64  `json:"bytes"`
	Modified  int64  `json:"modified"`
}
