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
		id, obj, ok := strings.Cut(strings.TrimPrefix(u.Path, "/"), "/")
		key = u.Host + "/" + id
		if ok {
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

func (c LinkCodec) Rewrite(text string) (string, error) {
	var failure error
	result := links.ReplaceAllStringFunc(text, func(raw string) string {
		trimmed := strings.TrimRight(raw, ",.;!")
		link, err := c.Resolve(trimmed)
		if err != nil {
			failure = err
			return raw
		}
		return link + strings.TrimPrefix(raw, trimmed)
	})
	return result, failure
}

func (c LinkCodec) Check(text string, resolve func(host, id, object string) bool) error {
	for _, raw := range links.FindAllString(text, -1) {
		raw = strings.TrimRight(raw, ",.;!")
		u, err := url.Parse(raw)
		if err != nil {
			return err
		}
		id, obj, _ := strings.Cut(strings.TrimPrefix(u.Path, "/"), "/")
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
