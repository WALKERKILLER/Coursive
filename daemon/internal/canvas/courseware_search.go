package canvas

import (
	"path"
	"strings"
	"unicode"
)

func Squash(s string) string {
	return strings.Map(func(r rune) rune {
		if unicode.IsSpace(r) || unicode.IsPunct(r) || unicode.IsSymbol(r) {
			return -1
		}
		return unicode.ToLower(r)
	}, s)
}

func (p PageIndex) Find(snippet string, imgs []string) int {
	for _, img := range imgs {
		for _, it := range p {
			if it.Img != "" && path.Base(it.Img) == path.Base(img) {
				return it.Page + 1
			}
		}
	}
	s := Squash(snippet)
	for _, it := range p {
		t := []rune(Squash(it.Text))
		if len(t) >= 6 && strings.Contains(s, string(t[:min(len(t), 24)])) {
			return it.Page + 1
		}
	}
	return 0
}
