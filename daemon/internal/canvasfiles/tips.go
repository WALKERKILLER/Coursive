package canvasfiles

import (
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"io"
	"os"
	"slices"
	"strings"
)

// Tips names the newest changes of a canvas.
type Tips struct {
	IDs     []string
	listing string
}

// ReadTips returns the changes that no other change follows. It reads the
// history again only if files were added or removed since prior.
func ReadTips(root *os.Root, prior Tips) (Tips, error) {
	dir, err := root.Open("changes")
	if errors.Is(err, os.ErrNotExist) {
		return Tips{}, nil
	}
	if err != nil {
		return Tips{}, err
	}
	names, err := dir.Readdirnames(65537)
	_ = dir.Close()
	if err != nil && err != io.EOF {
		return Tips{}, err
	}
	slices.Sort(names)
	sum := sha256.Sum256([]byte(strings.Join(names, "\n")))
	listing := hex.EncodeToString(sum[:])
	if listing == prior.listing {
		return prior, nil
	}
	nodes, _, err := history(root)
	if err != nil {
		return Tips{}, err
	}
	followed := map[string]bool{}
	for _, n := range nodes {
		for _, p := range n.Parents {
			followed[p] = true
		}
	}
	out := Tips{listing: listing}
	for _, n := range nodes {
		if !followed[n.id] {
			out.IDs = append(out.IDs, n.id)
		}
	}
	return out, nil
}

// Shows reports whether what a reader sees now includes every named change.
// A change whose content is still on its way does not count.
func Shows(root *os.Root, changes []string) (bool, error) {
	view, err := ReadAt(root, "")
	if errors.Is(err, ErrIncomplete) {
		return false, nil
	}
	if err != nil {
		return false, err
	}
	nodes, _, err := history(root)
	if err != nil {
		return false, err
	}
	shown := map[string]bool{}
	for _, id := range view.Heads {
		shown[id] = true
	}
	for _, n := range slices.Backward(nodes) { // Children come after their parents.
		if shown[n.id] {
			for _, p := range n.Parents {
				shown[p] = true
			}
		}
	}
	return !slices.ContainsFunc(changes, func(id string) bool { return !shown[id] }), nil
}
