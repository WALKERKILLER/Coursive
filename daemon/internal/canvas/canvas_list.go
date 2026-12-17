package canvas

type CanvasSummary struct {
	ID            string   `json:"id"`
	SpaceID       string   `json:"spaceId"`
	LectureID     string   `json:"lectureId,omitempty"`
	Kind          string   `json:"kind"`
	Title         string   `json:"title"`
	PackIDs       []string `json:"pack_ids"`
	Pinned        bool     `json:"pinned"`
	CardCount     int      `json:"card_count"`
	PendingDrafts int      `json:"pending_drafts"`
	UpdatedAt     int64    `json:"updated_at"`
	OpenedMillis  int64    `json:"-"`
	LastOpenedAt  int64    `json:"last_opened_at"`
}

// CanvasPatch changes a canvas's title, course or pin; LastOpenedAt records
// a visit on this device.
type CanvasPatch struct {
	Title        *string   `json:"title"`
	PackIDs      *[]string `json:"pack_ids"`
	Pinned       *bool     `json:"pinned"`
	LastOpenedAt *int64    `json:"last_opened_at"`
}
