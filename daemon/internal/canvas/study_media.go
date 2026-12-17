package canvas

type StudyMediaClip struct {
	Text         string `json:"text"`
	ImagePath    string `json:"image_path,omitempty"`
	Fingerprint  string `json:"fingerprint"`
	Availability string `json:"availability"`
}
