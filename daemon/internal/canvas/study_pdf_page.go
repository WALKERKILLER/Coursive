package canvas

import (
	"math"
	"unicode/utf16"
)

type StudyTextBox struct {
	Start int     `json:"start"`
	End   int     `json:"end"`
	X     float64 `json:"x"`
	Y     float64 `json:"y"`
	W     float64 `json:"w"`
	H     float64 `json:"h"`
}

type StudyPDFPage struct {
	File   string         `json:"file"`
	Width  int            `json:"width"`
	Height int            `json:"height"`
	Text   string         `json:"text"`
	Count  int            `json:"count"`
	Boxes  []StudyTextBox `json:"boxes"`
}

// Normalize helper output without changing the text referenced by saved quotes.
// Some fonts extend outside the crop box. Keep only visible glyphs whose
// half-open ranges do not bisect a UTF-16 surrogate pair.
func (p *StudyPDFPage) NormalizeBoxes() {
	units := utf16.Encode([]rune(p.Text))
	valid := func(i int) bool {
		return i >= 0 && i <= len(units) && (i == len(units) || units[i] < 0xdc00 || units[i] > 0xdfff)
	}
	boxes := p.Boxes[:0]
	for _, b := range p.Boxes {
		if len(boxes) >= 20000 {
			break
		}
		if b.End <= b.Start || !valid(b.Start) || !valid(b.End) || math.IsInf(b.W, 0) || math.IsInf(b.H, 0) {
			continue
		}
		right, bottom := min(1, b.X+b.W), min(1, b.Y+b.H)
		b.X, b.Y = max(0, b.X), max(0, b.Y)
		if !(right > b.X && bottom > b.Y) {
			continue
		}
		b.W, b.H = right-b.X, bottom-b.Y
		boxes = append(boxes, b)
	}
	p.Boxes = boxes
}
