package canvasfiles

import (
	"cmp"
	"encoding/json"
	"errors"
	"os"
	"slices"
	"strings"
)

const excerptLength = 80

// DeletedCard is a card that an earlier revision has and the current canvas
// does not.
type DeletedCard struct {
	ID    string `json:"id"`
	Type  string `json:"type"`
	Title string `json:"title"`
	// Excerpt is the first line of the text. Most text cards share one title.
	Excerpt   string `json:"excerpt"`
	DeletedAt int64  `json:"deleted_at"`
	// Revision is the last one that still contains the card.
	Revision string `json:"revision"`
}

// DeletedCards lists cards deleted at since (in milliseconds) or later, the
// newest first, and whether more follow this page. The history already keeps
// them, so this only reads.
func DeletedCards(board *os.Root, since int64, offset, limit int) ([]DeletedCard, bool, error) {
	root, err := partsRoot(board)
	if errors.Is(err, os.ErrNotExist) {
		return nil, false, nil
	}
	if err != nil {
		return nil, false, err
	}
	defer root.Close()
	nodes, _, err := history(root)
	if err != nil {
		return nil, false, err
	}
	current, err := ReadAt(root, "")
	if err != nil {
		return nil, false, err
	}
	index := make(map[string]revision, len(nodes))
	written, removed := map[string][]revision{}, map[string][]revision{}
	for _, n := range nodes {
		index[n.id] = n
		for key, hash := range n.Parts {
			if !strings.HasPrefix(key, "cards/") || current.parts[key] != "" {
				continue
			}
			if hash == "" {
				removed[key] = append(removed[key], n)
			} else {
				written[key] = append(written[key], n)
			}
		}
	}
	type deletion struct {
		key string
		revision
	}
	var found []deletion
	for key, nodes := range removed {
		last := slices.MaxFunc(nodes, func(a, b revision) int { return cmp.Compare(a.UpdatedAt, b.UpdatedAt) })
		if last.UpdatedAt >= since {
			found = append(found, deletion{key, last})
		}
	}
	slices.SortFunc(found, func(a, b deletion) int {
		return cmp.Or(cmp.Compare(b.UpdatedAt, a.UpdatedAt), strings.Compare(a.key, b.key))
	})
	found = found[min(offset, len(found)):]
	more := len(found) > limit
	var cards []DeletedCard
	for _, d := range found[:min(limit, len(found))] {
		var last revision
		for _, n := range written[d.key] {
			if ancestor(index, n.id, d.revision) {
				last = n
			}
		}
		if last.id == "" {
			continue
		}
		card, err := deletedCard(root, d.key, last.Parts[d.key])
		if errors.Is(err, ErrIncomplete) {
			continue
		}
		if err != nil {
			return nil, false, err
		}
		card.DeletedAt = d.UpdatedAt
		card.Revision = lastWith(index, d.revision, last, removed[d.key])
		cards = append(cards, card)
	}
	return cards, more, nil
}

// lastWith picks the parent of the deletion that has the card with all later
// ink, or the change that wrote the card if that parent also saw a deletion.
func lastWith(index map[string]revision, deletion, written revision, removed []revision) string {
	sees := func(n revision, id string) bool { return n.id == id || ancestor(index, id, n) }
	for _, id := range deletion.Parents {
		parent := index[id]
		if sees(parent, written.id) && !slices.ContainsFunc(removed, func(n revision) bool {
			return sees(parent, n.id) && !sees(written, n.id)
		}) {
			return id
		}
	}
	return written.id
}

func deletedCard(root *os.Root, key, hash string) (DeletedCard, error) {
	data, err := readVerifiedPart(root, key, hash)
	if err != nil {
		return DeletedCard{}, err
	}
	var r record
	if json.Unmarshal(data, &r) != nil || r.Value == nil {
		return DeletedCard{}, ErrInvalid
	}
	card := DeletedCard{
		ID: stringField(r.Value, "id"), Type: stringField(r.Value, "type"),
		Title: cmp.Or(stringField(r.Value, "header_title"), stringField(r.Value, "title")),
	}
	if r.Body == "" {
		return card, nil
	}
	if !validHash(r.Body) {
		return DeletedCard{}, ErrInvalid
	}
	body, err := readVerifiedPart(root, "bodies/"+strings.TrimPrefix(key, "cards/"), r.Body)
	if err != nil {
		return DeletedCard{}, err
	}
	for line := range strings.Lines(string(body)) {
		if line = strings.TrimSpace(strings.TrimLeft(line, "#>-*+ \t")); line != "" {
			runes := []rune(line)
			card.Excerpt = string(runes[:min(len(runes), excerptLength)])
			break
		}
	}
	return card, nil
}
