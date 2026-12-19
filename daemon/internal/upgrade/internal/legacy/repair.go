package legacy

import (
	"bytes"
	"net/url"
	"path"
	"slices"
	"strings"

	"github.com/walkerkiller/coursive/daemon/internal/spaces"
)

// Notes, transcripts and chats can cite slides that were never downloaded, or
// lectures, files and courses deleted since. Each such link is pointed at the
// nearest target that still exists and kept as a read-only alias, like any
// other legacy link. Plan runs this, so verification replays it exactly.
func (t *Tree) repairLinks(targets []Target) error {
	redirected := map[string]int{}
	visit := func(text string) {
		for _, raw := range t.Links.Unresolved(text) {
			kind, key, to := t.fallback(raw)
			if key == "" || t.Links.Aliases[key] != "" {
				continue
			}
			t.Links.Aliases[key] = to
			redirected[kind]++
		}
	}
	for _, target := range targets {
		ext := strings.ToLower(path.Ext(target.Name))
		if target.Role == "recovery" || target.Role == "receipt" || target.Role == "database" || !slices.Contains([]string{".json", ".jsonl", ".md", ".txt", ".srt"}, ext) {
			continue
		}
		if target.Size > 128<<20 {
			continue
		}
		data, err := t.Source(target.Name).ReadFile(target.Name)
		if err != nil {
			return err
		}
		if !bytes.Contains(data, []byte("coursive://")) {
			continue
		}
		if ext != ".json" && ext != ".jsonl" {
			visit(string(data))
			continue
		}
		records := [][]byte{data}
		if ext == ".jsonl" {
			records = bytes.Split(data, []byte{'\n'})
		}
		for _, record := range records {
			// Malformed records fail conversion with their own error.
			if v, err := decode(record); err == nil {
				walkStrings(v, visit)
			}
		}
	}
	kinds := make([]string, 0, len(redirected))
	for kind := range redirected {
		kinds = append(kinds, kind)
	}
	slices.Sort(kinds)
	for _, kind := range kinds {
		t.Repairs = append(t.Repairs, Repair{Kind: "links_redirected", Missing: kind, Count: redirected[kind]})
	}
	return nil
}

// fallback names the alias key Resolve looks up for raw and the closest
// surviving target, or an empty key when raw has no safe fallback.
func (t *Tree) fallback(raw string) (kind, key, to string) {
	u, err := url.Parse(raw)
	if err != nil || u.Scheme != "coursive" {
		return "", "", ""
	}
	host := strings.ToLower(u.Host)
	first, _, _ := strings.Cut(strings.TrimPrefix(u.Path, "/"), "/")
	personal := spaces.URI("space", t.Personal.ID)
	switch host {
	case "slide", "lecture":
		key = host + u.Path
	case "courseware":
		key = host + u.Path + "?file=" + u.Query().Get("file")
	case "file", "course":
		key, to = host+u.Path, personal
		if host == "file" {
			owner, _ := t.Owner(strings.TrimPrefix(u.Path, "/"))
			to = spaces.URI("space", owner.ID)
		}
		return host, key, to
	default:
		return "", "", ""
	}
	// A lecture's media or canvas, else the Space its folder belonged to.
	to = t.Links.Aliases["lecture/"+first]
	if to == "" {
		to = personal
		for dir, b := range t.Boards {
			if b.Lecture == first {
				to = spaces.URI("space", t.Owners[dir].ID)
			}
		}
	}
	return host, key, to
}

func walkStrings(v any, visit func(string)) {
	switch v := v.(type) {
	case []any:
		for _, item := range v {
			walkStrings(item, visit)
		}
	case object:
		for key, item := range v {
			if !opaque(key) {
				walkStrings(item, visit)
			}
		}
	case string:
		visit(v)
	}
}
