package canvas

import (
	"encoding/hex"
	"strings"
)

// ReadingPosition describes the first visible paragraph, independent of its layout.
type ReadingPosition struct {
	Quote      string  `json:"quote"`
	Ratio      float64 `json:"ratio"`
	Fraction   float64 `json:"fraction"`
	Heading    string  `json:"heading,omitempty"`
	Section    int     `json:"section"`
	Occurrence int     `json:"occurrence"`
	Updated    int64   `json:"updated,omitempty"`
}

func HexKey(key string, length int) bool {
	if len(key) != length {
		return false
	}
	_, err := hex.DecodeString(key)
	return err == nil && key == strings.ToLower(key)
}

func (p ReadingPosition) Valid() bool {
	return finite(p.Ratio) && p.Ratio >= 0 && p.Ratio <= 1 &&
		finite(p.Fraction) && p.Fraction >= 0 && p.Fraction <= 1 &&
		len(p.Quote) <= 512 && len(p.Heading) <= 1024 && p.Section >= 0 && p.Section <= 1000000 &&
		p.Occurrence >= 0 && p.Occurrence <= 1000000
}
