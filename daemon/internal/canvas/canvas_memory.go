package canvas

import (
	"encoding/json"
	"errors"
	"os"
	"unicode/utf8"

	"github.com/walkerkiller/coursive/daemon/internal/vault/filecommit"
)

// Canvas memory is what the learner and the assistant noted about cards:
// a summary, how well it is known and what is still unclear. It guides
// reading and is never cited as a source.
const (
	CanvasMemoryFile  = "study-memory.json"
	CanvasMemoryLimit = 4 << 20
)

type CardMemory struct {
	Summary       string   `json:"summary,omitempty"`
	Mastery       string   `json:"mastery,omitempty"`
	OpenQuestions []string `json:"open_questions,omitempty"`
	UpdatedAt     int64    `json:"updated_at"`
}

// CardMemoryPatch changes the fields it names.
type CardMemoryPatch struct {
	Summary       *string   `json:"summary"`
	Mastery       *string   `json:"mastery"`
	OpenQuestions *[]string `json:"open_questions"`
}

// MemoryCluster is a group of cards joined by connections, titled after its
// first card. Clusters are derived on every read and never stored.
type MemoryCluster struct {
	Title   string   `json:"title"`
	CardIDs []string `json:"card_ids"`
}

type CanvasMemory struct {
	SchemaVersion int                   `json:"schema_version"`
	Revision      int64                 `json:"revision"`
	Cards         map[string]CardMemory `json:"cards"`
	Clusters      []MemoryCluster       `json:"clusters,omitempty"`
}

func ValidCardMemory(c CardMemory) bool {
	if len(c.Summary) > 16000 || !utf8.ValidString(c.Summary) || len(c.OpenQuestions) > 64 || c.UpdatedAt < 0 {
		return false
	}
	switch c.Mastery {
	case "", "learning", "review", "mastered":
	default:
		return false
	}
	for _, q := range c.OpenQuestions {
		if q == "" || len(q) > 2000 || !utf8.ValidString(q) {
			return false
		}
	}
	return true
}

func (c CardMemory) Empty() bool {
	return c.Summary == "" && c.Mastery == "" && len(c.OpenQuestions) == 0
}

func ReadCanvasMemory(root *os.Root, dir string) (CanvasMemory, error) {
	m := CanvasMemory{SchemaVersion: 1, Cards: map[string]CardMemory{}}
	raw, err := ReadCanvasJSON(root, dir+"/"+CanvasMemoryFile, CanvasMemoryLimit)
	if errors.Is(err, os.ErrNotExist) {
		return m, nil
	}
	if err != nil {
		return m, err
	}
	if json.Unmarshal(raw, &m) != nil || m.SchemaVersion != 1 || m.Revision < 0 {
		return m, ErrStudyInvalid
	}
	if m.Cards == nil {
		m.Cards = map[string]CardMemory{}
	}
	m.Clusters = nil
	return m, nil
}

// projectCanvasMemory drops notes on cards no longer on the canvas and
// derives the clusters.
func ProjectCanvasMemory(m *CanvasMemory, d StudyDocument) {
	ids := map[string]bool{}
	for _, o := range d.Objects {
		ids[o.ID] = true
	}
	for _, o := range d.PluginObjects {
		ids[o.ID] = true
	}
	for id, c := range m.Cards {
		if !ids[id] || !ValidCardMemory(c) {
			delete(m.Cards, id)
		}
	}
	edges := map[string][]string{}
	for _, c := range d.Connections {
		edges[c.From] = append(edges[c.From], c.To)
		edges[c.To] = append(edges[c.To], c.From)
	}
	seen := map[string]bool{}
	m.Clusters = nil
	for _, o := range d.Objects {
		if seen[o.ID] || len(edges[o.ID]) == 0 {
			continue
		}
		seen[o.ID] = true
		group := []string{o.ID}
		for i := 0; i < len(group); i++ {
			for _, next := range edges[group[i]] {
				if ids[next] && !seen[next] {
					seen[next] = true
					group = append(group, next)
				}
			}
		}
		if len(group) > 1 {
			m.Clusters = append(m.Clusters, MemoryCluster{Title: o.Title, CardIDs: group})
		}
	}
}

func WriteCanvasMemory(root *os.Root, dir string, m CanvasMemory) error {
	m.Clusters = nil
	b, err := json.Marshal(m)
	if err != nil {
		return err
	}
	if len(b) > CanvasMemoryLimit {
		return ErrStudyLimit
	}
	return filecommit.PrivateBytes(root, dir+"/"+CanvasMemoryFile, b)
}
