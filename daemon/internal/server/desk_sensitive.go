package server

import (
	"regexp"
	"strings"
)

var (
	memoryLink     = regexp.MustCompile(`coursive://[^\s\x0b\x{FEFF}\p{Z}]+`)
	memoryID       = regexp.MustCompile(`[0-9]{17}[0-9Xx]`)
	memoryBank     = regexp.MustCompile(`[3-6](?:[ -]?[0-9]){14,18}`)
	memoryPhone    = regexp.MustCompile(`1[3-9][0-9]{9}`)
	memoryKey      = regexp.MustCompile(`\b(?:sk-[A-Za-z0-9_-]{16,}|ghp_[A-Za-z0-9]{20,}|AKIA[0-9A-Z]{16})\b`)
	memoryPassword = regexp.MustCompile(`(?i)(?:密码|口令|password|passwd)[\s\x0b\x{FEFF}\p{Z}]*(?:是|为|[:：=])[\s\x0b\x{FEFF}\p{Z}]*[^\s\x0b\x{FEFF}\p{Z}]+`)
)

func asciiDigit(b byte) bool  { return b >= '0' && b <= '9' }
func asciiLetter(b byte) bool { return b >= 'a' && b <= 'z' || b >= 'A' && b <= 'Z' }

// Scan candidates with explicit boundaries. Go regexp has no lookbehind.
func sensitiveMemory(text string) bool {
	t := memoryLink.ReplaceAllString(text, " ")
	for _, re := range []*regexp.Regexp{memoryID, memoryBank, memoryPhone} {
		for pos := 0; pos < len(t); {
			pair := re.FindStringIndex(t[pos:])
			if pair == nil {
				break
			}
			i, j := pos+pair[0], pos+pair[1]
			pos = i + 1
			var prev, next byte
			if i > 0 {
				prev = t[i-1]
			}
			if j < len(t) {
				next = t[j]
			}
			if asciiDigit(prev) || asciiDigit(next) {
				continue
			}
			v := t[i:j]
			switch re {
			case memoryID:
				if asciiLetter(prev) || asciiLetter(next) {
					continue
				}
				weights := [...]int{7, 9, 10, 5, 8, 4, 2, 1, 6, 3, 7, 9, 10, 5, 8, 4, 2}
				sum := 0
				for n, w := range weights {
					sum += int(v[n]-'0') * w
				}
				if strings.EqualFold(v[17:], string("10X98765432"[sum%11])) {
					return true
				}
			case memoryBank:
				sum, n := 0, 0
				for k := len(v) - 1; k >= 0; k-- {
					if !asciiDigit(v[k]) {
						continue
					}
					d := int(v[k] - '0')
					if n%2 == 1 {
						d *= 2
						if d > 9 {
							d -= 9
						}
					}
					n++
					sum += d
				}
				if sum%10 == 0 {
					return true
				}
			case memoryPhone:
				if !strings.ContainsRune("/=_-", rune(prev)) {
					return true
				}
			}
			pos = j
		}
	}
	return memoryKey.MatchString(t) || memoryPassword.MatchString(t)
}
