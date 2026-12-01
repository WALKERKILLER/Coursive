package library

import (
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"slices"
	"sort"
	"strings"
	"unicode/utf8"
)

// Older clients saved a delta DAG and immutable blobs. Read only the blobs
// selected by its single head; an explicit save publishes the regular document.
type studyPartChange struct {
	Version int               `json:"version"`
	Schema  int               `json:"schemaVersion"`
	Parents []string          `json:"parents"`
	Parts   map[string]string `json:"parts"`
}
type studyPartReader struct {
	root      *os.Root
	dir       string
	bytesLeft int64
	walkLeft  int
	changes   map[string]studyPartChange
}

func partHash(s string) bool {
	if len(s) != 64 || strings.ToLower(s) != s {
		return false
	}
	_, err := hex.DecodeString(s)
	return err == nil
}
func validPartKey(key string) bool {
	group, id, ok := strings.Cut(key, "/")
	if !ok {
		return false
	}
	switch group {
	case "board":
		return id == "state"
	case "orders":
		return slices.Contains([]string{"cards", "edges", "ink", "decisions"}, id)
	case "cards", "edges", "ink", "decisions":
		return partHash(id)
	}
	return false
}
func (r *studyPartReader) blob(group, hash, ext string) ([]byte, error) {
	if !partHash(hash) {
		return nil, ErrStudyInvalid
	}
	dir := r.dir + "/" + group
	if err := checkedStudyDir(r.root, dir, false); err != nil {
		return nil, err
	}
	name := dir + "/" + hash + ext
	info, err := r.root.Lstat(name)
	if err != nil {
		return nil, err
	}
	if !info.Mode().IsRegular() {
		return nil, ErrStudyInvalid
	}
	limit := min(r.bytesLeft, int64(StudyDocumentLimit))
	if info.Size() > limit {
		return nil, ErrStudyLimit
	}
	f, err := r.root.Open(name)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	b, err := io.ReadAll(io.LimitReader(f, limit+1))
	if err != nil {
		return nil, err
	}
	r.bytesLeft -= int64(len(b))
	if int64(len(b)) > limit {
		return nil, ErrStudyLimit
	}
	if studyHash(string(b)) != hash {
		return nil, fmt.Errorf("%w: part checksum", ErrStudyInvalid)
	}
	return b, nil
}
func (r *studyPartReader) manifest() (string, map[string]string, error) {
	dir := r.dir + "/changes"
	if err := checkedStudyDir(r.root, dir, false); err != nil {
		return "", nil, err
	}
	f, err := r.root.Open(dir)
	if err != nil {
		return "", nil, err
	}
	defer f.Close()
	entries, err := f.ReadDir(16385)
	if err != nil && !errors.Is(err, io.EOF) {
		return "", nil, err
	}
	if len(entries) > 16384 {
		return "", nil, ErrStudyLimit
	}
	parents := map[string]bool{}
	keys := map[string]bool{}
	for _, entry := range entries {
		id, ok := strings.CutSuffix(entry.Name(), ".json")
		if !ok || !partHash(id) {
			return "", nil, ErrStudyInvalid
		}
		data, err := r.blob("changes", id, ".json")
		if err != nil {
			return "", nil, err
		}
		var c studyPartChange
		if err = json.Unmarshal(data, &c); err != nil {
			return "", nil, err
		}
		if max(c.Schema, c.Version) != 1 || len(c.Parents) > 16 {
			return "", nil, ErrStudyInvalid
		}
		for _, p := range c.Parents {
			parents[p] = true
		}
		for k, h := range c.Parts {
			if !validPartKey(k) || h != "" && !partHash(h) {
				return "", nil, ErrStudyInvalid
			}
			keys[k] = true
		}
		r.changes[id] = c
	}
	var heads []string
	for id := range r.changes {
		if !parents[id] {
			heads = append(heads, id)
		}
	}
	for id := range parents {
		if _, ok := r.changes[id]; !ok {
			return "", nil, ErrStudyInvalid
		}
	}
	if len(heads) != 1 {
		return "", nil, fmt.Errorf("%w: incomplete or divergent part history", ErrStudyConflict)
	}
	if len(keys) > 65536 {
		return "", nil, ErrStudyLimit
	}
	// Hash-verified parent links cannot form a cycle without a hash collision.
	current := map[string]string{}
	for key := range keys {
		hash, err := r.valueAt(heads[0], key)
		if err != nil {
			return "", nil, err
		}
		if hash != "" {
			current[key] = hash
		}
	}
	return heads[0], current, nil
}

// Walk a key back to the most recent assignments on each branch. An explicit
// merge assignment wins; two unrelated assignments must agree or be resolved.
func (r *studyPartReader) valueAt(head, key string) (string, error) {
	stack := []string{head}
	seen := map[string]bool{}
	writes := map[string]string{}
	for len(stack) > 0 {
		id := stack[len(stack)-1]
		stack = stack[:len(stack)-1]
		if seen[id] {
			continue
		}
		seen[id] = true
		r.walkLeft--
		if r.walkLeft < 0 {
			return "", ErrStudyLimit
		}
		c := r.changes[id]
		if v, ok := c.Parts[key]; ok {
			writes[id] = v
			continue
		}
		stack = append(stack, c.Parents...)
	}
	if len(writes) > 1 {
		// A shared ancestor can also be reached through the unedited branch.
		stack = stack[:0]
		for id := range writes {
			stack = append(stack, r.changes[id].Parents...)
		}
		clear(seen)
		for len(stack) > 0 {
			id := stack[len(stack)-1]
			stack = stack[:len(stack)-1]
			if seen[id] {
				continue
			}
			seen[id] = true
			r.walkLeft--
			if r.walkLeft < 0 {
				return "", ErrStudyLimit
			}
			delete(writes, id)
			stack = append(stack, r.changes[id].Parents...)
		}
	}
	var value string
	first := true
	for _, v := range writes {
		if !first && v != value {
			return "", ErrStudyConflict
		}
		value = v
		first = false
	}
	return value, nil
}

func partArray[T any](b []byte, field string) ([]T, error) {
	var a []T
	if len(b) > 0 && strings.HasPrefix(strings.TrimSpace(string(b)), "{") {
		var fields map[string]json.RawMessage
		if err := json.Unmarshal(b, &fields); err != nil {
			return nil, err
		}
		b = fields[field]
	}
	err := json.Unmarshal(b, &a)
	return a, err
}
func orderedParts[T any](values map[string]T, order []string) ([]T, error) {
	if order == nil {
		order = make([]string, 0, len(values))
		for id := range values {
			order = append(order, id)
		}
		sort.Strings(order)
	}
	if len(order) != len(values) {
		return nil, ErrStudyInvalid
	}
	out := make([]T, 0, len(order))
	for _, id := range order {
		item, ok := values[id]
		if !ok {
			return nil, ErrStudyInvalid
		}
		out = append(out, item)
		delete(values, id)
	}
	return out, nil
}

func readSplitNotebook(root *os.Root, dir string) (StudyDocument, error) {
	d := emptyNotebook()
	base := dir + "/study-parts"
	if err := checkedStudyDir(root, base, false); err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return d, nil
		}
		return d, err
	}
	r := studyPartReader{root: root, dir: base, bytesLeft: 4 * StudyDocumentLimit, walkLeft: 8 << 20, changes: map[string]studyPartChange{}}
	head, parts, err := r.manifest()
	if err != nil {
		return d, err
	}
	b, err := r.blob("board/state", parts["board/state"], ".json")
	if err != nil {
		return d, err
	}
	d = StudyDocument{Camera: emptyNotebook().Camera}
	if err = json.Unmarshal(b, &d); err != nil {
		return d, err
	}
	if len(d.Objects)+len(d.Strokes)+len(d.Connections) != 0 {
		return d, ErrStudyInvalid
	}
	cards := map[string]StudyObject{}
	strokes := map[string]StudyStroke{}
	edges := map[string]StudyConnection{}
	decisions := map[string]json.RawMessage{}
	order := map[string][]string{}
	delete(parts, "board/state")
	for key, h := range parts {
		group, id, _ := strings.Cut(key, "/")
		data, err := r.blob(key, h, ".json")
		if err != nil {
			return d, err
		}
		switch group {
		case "orders":
			order[id], err = partArray[string](data, "ids")
			if err != nil {
				return d, err
			}
		case "ink":
			ink, err := partArray[StudyStroke](data, "strokes")
			if err != nil {
				return d, err
			}
			for _, s := range ink {
				if _, ok := strokes[s.ID]; ok {
					return d, ErrStudyInvalid
				}
				strokes[s.ID] = s
			}
		default:
			var part struct {
				Value json.RawMessage
				Body  string
			}
			if err = json.Unmarshal(data, &part); err != nil {
				return d, err
			}
			var identity struct{ ID string }
			if err = json.Unmarshal(part.Value, &identity); err != nil {
				return d, err
			}
			if !validStudyID(identity.ID) || studyHash(identity.ID) != id {
				return d, ErrStudyInvalid
			}
			switch group {
			case "cards":
				var c struct {
					StudyObject
					Material struct {
						Original        string
						OriginalIsAsset bool `json:"original_is_asset"`
					}
				}
				if err = json.Unmarshal(part.Value, &c); err != nil {
					return d, err
				}
				if c.Material.Original != "" {
					c.Source = c.Material.Original
					if c.Material.OriginalIsAsset {
						c.Path = c.Source
					}
				}
				if part.Body != "" {
					body, err := r.blob("bodies/"+id, part.Body, ".md")
					if err != nil {
						return d, err
					}
					if !utf8.Valid(body) {
						return d, ErrStudyInvalid
					}
					c.Text = string(body)
				}
				cards[c.ID] = c.StudyObject
			case "edges":
				var e StudyConnection
				if err = json.Unmarshal(part.Value, &e); err != nil {
					return d, err
				}
				edges[e.ID] = e
			case "decisions":
				decisions[identity.ID] = part.Value
			}
		}
	}
	if d.Objects, err = orderedParts(cards, order["cards"]); err != nil {
		return d, err
	}
	if d.Strokes, err = orderedParts(strokes, order["ink"]); err != nil {
		return d, err
	}
	if d.Connections, err = orderedParts(edges, order["edges"]); err != nil {
		return d, err
	}
	if d.deskDecisions, err = orderedParts(decisions, order["decisions"]); err != nil {
		return d, err
	}
	if err = validateStudy(d, root, dir, true); err != nil {
		return d, err
	}
	d.BaseHash = head
	return d, nil
}
func emptyNotebook() StudyDocument {
	d := emptyStudy()
	d.Camera.Z = 1
	d.Objects = []StudyObject{}
	return d
}
