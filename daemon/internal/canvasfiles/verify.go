package canvasfiles

import (
	"bytes"
	"cmp"
	"encoding/json"
	"errors"
	"os"
	"slices"
	"strings"
)

// Audit is the result of replaying a canvas from its files. It carries IDs,
// counts and reasons, never anything the learner wrote.
type Audit struct {
	Changes int      `json:"changes"`
	Heads   []string `json:"heads"`
	// MatchesCurrent tells whether the replay ends in the document that the
	// canvas opens with now.
	MatchesCurrent bool          `json:"matches_current"`
	FirstFailure   *AuditFailure `json:"first_failure"`
}

type AuditFailure struct {
	Change string `json:"change"`
	Reason string `json:"reason"`
	// The kind of the part at fault and the hash that the change names for it.
	Part string `json:"part,omitempty"`
	Hash string `json:"hash,omitempty"`
}

func (a Audit) Valid() bool { return a.FirstFailure == nil && a.MatchesCurrent }

const (
	reasonMissingPart     = "missing_part"
	reasonDamagedPart     = "damaged_part"
	reasonInvalidPart     = "invalid_part"
	reasonInvalidDocument = "invalid_document"

	auditCacheLimit = 256 << 20
)

type auditReader struct {
	root  *os.Root
	parts map[string][]byte
	size  int
}

// Every change after the one that wrote a part reads it again.
func (r *auditReader) read(key, hash string) ([]byte, error) {
	name := blobPath(key, hash)
	if data, ok := r.parts[name]; ok {
		return data, nil
	}
	data, err := readVerifiedPart(r.root, key, hash)
	if err != nil {
		return nil, err
	}
	if r.size += len(data); r.size > auditCacheLimit {
		r.parts, r.size = map[string][]byte{}, len(data)
	}
	r.parts[name] = data
	return data, nil
}

// check reads what one change names, including the body behind a card.
func (r *auditReader) check(node revision) (*AuditFailure, error) {
	keys := make([]string, 0, len(node.Parts))
	for key, hash := range node.Parts {
		if hash != "" {
			keys = append(keys, key)
		}
	}
	slices.Sort(keys)
	for _, key := range keys {
		hash := node.Parts[key]
		kind, id, _ := strings.Cut(key, "/")
		data, failure, err := r.part(node.id, kind, key, hash)
		if failure != nil || err != nil {
			return failure, err
		}
		if kind != "cards" {
			continue
		}
		var card record
		if json.Unmarshal(data, &card) != nil || card.Body != "" && !validHash(card.Body) {
			return &AuditFailure{node.id, reasonInvalidPart, kind, hash}, nil
		}
		if card.Body == "" {
			continue
		}
		if _, failure, err = r.part(node.id, "bodies", "bodies/"+id, card.Body); failure != nil || err != nil {
			return failure, err
		}
	}
	return nil, nil
}

func (r *auditReader) part(change, kind, key, hash string) ([]byte, *AuditFailure, error) {
	data, err := r.read(key, hash)
	if err == nil {
		return data, nil, nil
	}
	reason := reasonInvalidPart
	if errors.Is(err, ErrIncomplete) {
		reason = reasonDamagedPart
		if _, e := r.root.Lstat(blobPath(key, hash)); errors.Is(e, os.ErrNotExist) {
			reason = reasonMissingPart
		}
	} else if !errors.Is(err, ErrInvalid) {
		return nil, nil, err
	}
	return nil, &AuditFailure{change, reason, kind, hash}, nil
}

// Verify replays every change of a board in parent order and stops at the
// first one that fails. It only reads.
func Verify(board *os.Root) (Audit, error) {
	root, err := partsRoot(board)
	if err != nil {
		return Audit{}, err
	}
	defer root.Close()
	nodes, broken, err := scanChanges(root)
	if err != nil {
		return Audit{}, err
	}
	audit := Audit{Changes: len(nodes) + len(broken), Heads: heads(nodes)}
	reader := &auditReader{root: root, parts: map[string][]byte{}}
	for i, node := range nodes {
		if audit.FirstFailure, err = reader.check(node); err != nil || audit.FirstFailure != nil {
			return audit, err
		}
		// Only ancestors matter, and they all come earlier in this order.
		if _, err = project(root, nodes[:i+1], false, node.id, reader.read); err != nil {
			var file *os.PathError
			if errors.As(err, &file) {
				return audit, err
			}
			audit.FirstFailure = &AuditFailure{Change: node.id, Reason: reasonInvalidDocument}
			return audit, nil
		}
	}
	if audit.FirstFailure = firstBroken(broken); audit.FirstFailure != nil {
		return audit, nil
	}
	replayed, err := project(root, nodes, false, "", reader.read)
	if err != nil {
		return audit, err
	}
	current, err := ReadAt(root, "")
	if err != nil {
		return audit, err
	}
	audit.MatchesCurrent = !current.Incomplete && replayed.Token == current.Token && bytes.Equal(replayed.Document, current.Document)
	return audit, nil
}

func heads(nodes []revision) []string {
	tips := map[string]bool{}
	for _, node := range nodes {
		for _, parent := range node.Parents {
			delete(tips, parent)
		}
		tips[node.id] = true
	}
	out := make([]string, 0, len(tips))
	for id := range tips {
		out = append(out, id)
	}
	slices.Sort(out)
	return out
}

// A change whose own record is unusable explains the ones that wait for it.
func firstBroken(broken map[string]string) *AuditFailure {
	var failures []AuditFailure
	for id, reason := range broken {
		failures = append(failures, AuditFailure{Change: id, Reason: reason})
	}
	if len(failures) == 0 {
		return nil
	}
	first := slices.MinFunc(failures, func(a, b AuditFailure) int {
		waits := func(f AuditFailure) int {
			if f.Reason == reasonMissingParent {
				return 1
			}
			return 0
		}
		return cmp.Or(cmp.Compare(waits(a), waits(b)), strings.Compare(a.Change, b.Change))
	})
	return &first
}
