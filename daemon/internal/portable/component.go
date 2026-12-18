package portable

import (
	"strings"
	"unicode"
	"unicode/utf8"

	"golang.org/x/text/unicode/norm"
)

func ReservedName(name string) bool {
	base, _, _ := strings.Cut(name, ".")
	base = strings.ToUpper(strings.TrimRight(base, " "))
	switch base {
	case "CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$":
		return true
	}
	if strings.HasPrefix(base, "COM") || strings.HasPrefix(base, "LPT") {
		n := base[3:]
		return utf8.RuneCountInString(n) == 1 && strings.Contains("123456789¹²³", n)
	}
	return false
}

// Component returns a single canonical segment. Escape a device name even
// if it only becomes one after truncation (for example CON.longname).
func Component(value, fallback string, runes, bytes int) string {
	clean := strings.Map(func(r rune) rune {
		if unicode.IsControl(r) || strings.ContainsRune(`<>:"/\|?*`, r) {
			return -1
		}
		return r
	}, strings.ToValidUTF8(value, ""))
	clean = norm.NFC.String(strings.Join(strings.Fields(clean), " "))
	clean = strings.Trim(clean, " .")
	var b strings.Builder
	for _, r := range clean {
		if runes <= 0 || b.Len()+utf8.RuneLen(r) > bytes {
			break
		}
		b.WriteRune(r)
		runes--
	}
	result := strings.TrimRight(b.String(), " .")
	if result == "" {
		return fallback
	}
	if ReservedName(result) {
		return Component("_"+result, fallback, utf8.RuneCountInString(result)+runes, bytes)
	}
	return result
}
