package canvas

// StudyOrigin names the card a fork was copied from, at the source canvas's
// revision when it was copied.
type StudyOrigin struct {
	CanvasID string `json:"canvas_id"`
	CardID   string `json:"card_id"`
	Revision int64  `json:"revision"`
	ForkedAt int64  `json:"forked_at"`
}

func (o StudyOrigin) valid() bool {
	return o.CanvasID != "" && len(o.CanvasID) <= 1024 && ValidStudyID(o.CardID) && o.Revision >= 0 && o.ForkedAt >= 0
}

// ForkedCard is a copy ready to be placed: the card with its own files and
// the ink written on it, both at the source position.
type ForkedCard struct {
	Objects []StudyObject `json:"objects"`
	Strokes []StudyStroke `json:"strokes"`
}

// flattenCard keeps a card's readable text and nothing that needs its type.
func FlattenCard(c *StudyObject) {
	if c.Text == "" {
		c.Text = StudyText(*c)
	}
	if c.Text == "" {
		c.Text = c.Title
	}
	c.Type, c.Blocks, c.Responses = "text", nil, nil
}
