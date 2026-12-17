package canvas

import (
	"strings"
	"unicode/utf8"
)

// DisplayedPage is a match against the text visible in a classroom snapshot.
// It carries no recording position. A teacher can discuss another page.
type DisplayedPage struct {
	File     string `json:"file"`
	Name     string `json:"name"`
	Page     int    `json:"page"`
	Text     string `json:"text"`
	Revision string `json:"revision"`
}

func VisiblePageScores(ocr string, index PageIndex) map[int][]string {
	visible := Squash(ocr)
	byPage := make(map[int][]string)
	for _, block := range index {
		if block.Page < 0 || block.Type != "text" {
			continue
		}
		text := strings.TrimSpace(block.Text)
		match := Squash(text)
		if utf8.RuneCountInString(match) < 6 || !strings.Contains(visible, match) {
			continue
		}
		unique := true
		for _, prev := range byPage[block.Page+1] {
			if strings.Contains(Squash(prev), match) || strings.Contains(match, Squash(prev)) {
				unique = false
				break
			}
		}
		if unique {
			byPage[block.Page+1] = append(byPage[block.Page+1], text)
		}
	}
	return byPage
}
