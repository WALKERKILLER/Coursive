package spaces

import (
	"fmt"
	"net/url"
	"regexp"
	"strconv"
	"strings"
)

const AliasesFile = "migration-aliases.json"

// Alias keys describe whole URI resources. The resolver never interprets
// an ID prefix. Suffixes such as a page, ink flag or range are preserved.
type LinkCodec struct {
	Aliases map[string]string `json:"aliases"`
}

func URI(kind string, ids ...string) string {
	out := "coursive://" + kind
	for _, id := range ids {
		out += "/" + url.PathEscape(id)
	}
	return out
}
func (c LinkCodec) Resolve(raw string) (string, error) {
	u, err := url.Parse(raw)
	if err != nil || u.Scheme != "coursive" || u.User != nil {
		return "", fmt.Errorf("invalid link %q", raw)
	}
	q, err := url.ParseQuery(u.RawQuery)
	if err != nil {
		return "", err
	}
	key := strings.ToLower(u.Host) + u.Path
	var suffix string
	switch u.Host {
	case "courseware":
		key += "?file=" + q.Get("file")
		q.Del("file")
	case "notebook", "canvas":
		id, obj, e := segments(u)
		if e != nil {
			return "", e
		}
		key = u.Host + "/" + id
		if obj != "" {
			suffix = "/" + url.PathEscape(obj)
		}
	case "lecture":
		for _, field := range []struct{ old, next string }{{"t", "start_ms"}, {"end", "end_ms"}} {
			if v := q.Get(field.old); v != "" && !q.Has(field.next) {
				sec, e := strconv.ParseInt(v, 10, 53)
				if e != nil || sec < 0 {
					return "", fmt.Errorf("invalid media time in %q", raw)
				}
				q.Set(field.next, strconv.FormatInt(sec*1000, 10))
			}
			q.Del(field.old)
		}
	}
	if target := c.Aliases[key]; target != "" {
		u, err = url.Parse(target + suffix)
		if err != nil || u.Scheme != "coursive" {
			return "", ErrGraph
		}
		for k, v := range u.Query() {
			if !q.Has(k) {
				q[k] = v
			}
		}
	} else if u.Host != "material" && u.Host != "canvas" && u.Host != "space" {
		return "", fmt.Errorf("unresolved link %q", raw)
	}
	u.RawQuery = q.Encode()
	return u.String(), nil
}

var links = regexp.MustCompile("coursive://[^\\s<>\\[\\]()\"'`，。；！？]+")

// Literal URI templates in the generated library guide have no identity.
// Only skip an explicit placeholder. A truncated or unknown real link fails.
var guideTemplate = regexp.MustCompile(`^coursive://(lecture|courseware|slide|file|notebook)/<[^<>\r\n]+>`)

func linkSpans(text string) [][2]int {
	var spans [][2]int
	for _, match := range links.FindAllStringIndex(text, -1) {
		if !guideTemplate.MatchString(text[match[0]:]) {
			spans = append(spans, [2]int{match[0], match[1]})
		}
	}
	return spans
}

func (c LinkCodec) Rewrite(text string) (string, error) {
	var result strings.Builder
	last := 0
	for _, span := range linkSpans(text) {
		raw := strings.TrimRight(text[span[0]:span[1]], ",.;!")
		link, err := c.Resolve(raw)
		if err != nil {
			return "", err
		}
		result.WriteString(text[last:span[0]])
		result.WriteString(link)
		last = span[0] + len(raw)
	}
	if last == 0 {
		return text, nil
	}
	result.WriteString(text[last:])
	return result.String(), nil
}

// Unresolved lists the links in text that Rewrite would refuse.
func (c LinkCodec) Unresolved(text string) []string {
	var out []string
	for _, span := range linkSpans(text) {
		raw := strings.TrimRight(text[span[0]:span[1]], ",.;!")
		if _, err := c.Resolve(raw); err != nil {
			out = append(out, raw)
		}
	}
	return out
}

func (c LinkCodec) Check(text string, resolve func(host, id, object string) bool) error {
	for _, span := range linkSpans(text) {
		raw := strings.TrimRight(text[span[0]:span[1]], ",.;!")
		u, err := url.Parse(raw)
		if err != nil {
			return err
		}
		id, obj, e := segments(u)
		if e != nil {
			return e
		}
		if !validID(id) || !resolve(u.Host, id, obj) {
			return fmt.Errorf("unresolved destination %q", raw)
		}
		q := u.Query()
		for _, key := range []string{"page", "start_ms", "end_ms"} {
			if !q.Has(key) {
				continue
			}
			val, err := strconv.ParseInt(q.Get(key), 10, 64)
			if err != nil || val < 0 || key == "page" && val == 0 {
				return fmt.Errorf("invalid coordinate %q", raw)
			}
		}
	}
	return nil
}
