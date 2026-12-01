package library

import (
	"bytes"
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"io"
	"os"
	"slices"
	"sort"
	"strings"
	"time"
)

type CardMemory struct {
	Summary       string   `json:"summary"`
	Mastery       string   `json:"mastery"`
	Concepts      []string `json:"concepts"`
	OpenQuestions []string `json:"open_questions"`
	InkIntents    []string `json:"ink_intents"`
	UpdatedAt     int64    `json:"updated_at"`
}
type CanvasBrief struct {
	Goal      string `json:"goal"`
	Summary   string `json:"summary"`
	UpdatedAt int64  `json:"updated_at"`
}
type MemoryCluster struct {
	ID        string   `json:"id"`
	Title     string   `json:"title"`
	Summary   string   `json:"summary"`
	CardIDs   []string `json:"card_ids"`
	Relations []string `json:"relations"`
}
type StudyMemory struct {
	SourceExcerpts map[string]string     `json:"source_excerpts,omitempty"` // Read-only projection of visible external note cards.
	SchemaVersion  int                   `json:"schema_version"`
	Revision       int64                 `json:"revision"`
	CanvasID       string                `json:"canvas_id"`
	Brief          CanvasBrief           `json:"brief"`
	Clusters       []MemoryCluster       `json:"clusters"`
	Cards          map[string]CardMemory `json:"cards"`
}

func readMemory(h CanvasHandle) (StudyMemory, error) {
	m := StudyMemory{SchemaVersion: 1, CanvasID: h.CanonicalID, Clusters: []MemoryCluster{}, Cards: map[string]CardMemory{}}
	rel := h.Dir + "/study-memory.json"
	info, err := h.Root.Lstat(rel)
	if errors.Is(err, os.ErrNotExist) {
		return m, nil
	}
	if err != nil {
		return m, err
	}
	if !info.Mode().IsRegular() {
		return m, ErrStudyInvalid
	}
	if info.Size() > 4<<20 {
		return m, ErrStudyLimit
	}
	f, err := h.Root.Open(rel)
	if err != nil {
		return m, err
	}
	defer f.Close()
	b, err := io.ReadAll(io.LimitReader(f, (4<<20)+1))
	if err != nil {
		return m, err
	}
	if len(b) > 4<<20 {
		return m, ErrStudyLimit
	}
	if err = json.Unmarshal(b, &m); err != nil {
		return m, err
	}
	m.SourceExcerpts = nil
	if m.SchemaVersion != 1 || m.CanvasID != h.CanonicalID || m.Cards == nil {
		return m, ErrStudyInvalid
	}
	return m, nil
}

func memoryStrings(xs []string, maxCount, maxLen int) bool {
	if len(xs) > maxCount {
		return false
	}
	for _, v := range xs {
		if len(v) > maxLen {
			return false
		}
	}
	return true
}

func validateMemory(m StudyMemory, d StudyDocument, canvas string) error {
	if m.SchemaVersion != 1 || m.CanvasID != canvas || m.Cards == nil || len(m.Clusters) > 2000 || len(m.Cards) > 2000 || len(m.Brief.Summary) > 32000 || len(m.Brief.Goal) > 8000 {
		return ErrStudyInvalid
	}
	ids := map[string]bool{}
	for _, c := range d.Objects {
		ids[c.ID] = true
	}
	for _, c := range d.PluginObjects {
		ids[c.ID] = true
	}
	for id, c := range m.Cards {
		if !ids[id] || len(c.Summary) > 16000 || !slices.Contains([]string{"", "unknown", "learning", "review", "reviewing", "mastered"}, c.Mastery) || !memoryStrings(c.Concepts, 64, 256) || !memoryStrings(c.OpenQuestions, 64, 2000) || !memoryStrings(c.InkIntents, 64, 2000) {
			return ErrStudyInvalid
		}
	}
	seen := map[string]bool{}
	for _, cl := range m.Clusters {
		if !validStudyID(cl.ID) || seen[cl.ID] || len(cl.Title) > 960 || len(cl.Summary) > 16000 || len(cl.CardIDs) > 2000 || !memoryStrings(cl.Relations, 128, 2000) {
			return ErrStudyInvalid
		}
		seen[cl.ID] = true
		for _, id := range cl.CardIDs {
			if !ids[id] {
				return ErrStudyInvalid
			}
		}
	}
	return nil
}

// Connected cards and cards accepted in the same proposal form default clusters.
// Keep user-edited cluster titles and explicit memberships.
func projectMemory(m *StudyMemory, d StudyDocument) {
	valid := map[string]bool{}
	edges := map[string][]string{}
	commits := map[string]string{}
	for _, c := range d.PluginObjects {
		valid[c.ID] = true
	}
	for _, c := range d.Objects {
		valid[c.ID] = true
		if c.CommitID != "" {
			if id := commits[c.CommitID]; id != "" {
				edges[id] = append(edges[id], c.ID)
				edges[c.ID] = append(edges[c.ID], id)
			} else {
				commits[c.CommitID] = c.ID
			}
		}
	}
	for _, e := range d.Connections {
		edges[e.From] = append(edges[e.From], e.To)
		edges[e.To] = append(edges[e.To], e.From)
	}
	for id := range m.Cards {
		if !valid[id] {
			delete(m.Cards, id)
		}
	}
	seen := map[string]bool{}
	clusters := make([]MemoryCluster, 0, len(m.Clusters))
	for _, c := range m.Clusters {
		c.CardIDs = slices.DeleteFunc(c.CardIDs, func(id string) bool { return !valid[id] })
		if len(c.CardIDs) == 0 {
			continue
		}
		clusters = append(clusters, c)
		for _, id := range c.CardIDs {
			seen[id] = true
		}
	}
	for _, c := range d.Objects {
		if seen[c.ID] || len(edges[c.ID]) == 0 {
			continue
		}
		seen[c.ID] = true
		ids := []string{c.ID}
		for i := 0; i < len(ids); i++ {
			for _, id := range edges[ids[i]] {
				if valid[id] && !seen[id] {
					seen[id] = true
					ids = append(ids, id)
				}
			}
		}
		if len(ids) < 2 {
			continue
		}
		sort.Strings(ids)
		clusters = append(clusters, MemoryCluster{ID: "clu-" + studyHash(strings.Join(ids, "|"))[:16], Title: c.Title, CardIDs: ids, Relations: []string{}})
	}
	m.Clusters = clusters
}

func (l *Library) CanvasMemory(ctx context.Context, id string, next *StudyMemory, card string, patch json.RawMessage) (StudyMemory, error) {
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
	var empty StudyMemory
	h, err := l.resolveCanvas(ctx, id)
	if err != nil {
		return empty, err
	}
	defer h.Root.Close()
	if err = recoverCanvasTransaction(h); err != nil {
		return empty, err
	}
	d, err := readStudy(h.Root, h.Dir+"/study-canvas.json")
	if err != nil {
		return empty, err
	}
	m, err := readMemory(h)
	if err != nil {
		return empty, err
	}
	if next == nil && patch == nil {
		return l.projectCanvasMemory(ctx, h, d, m)
	}
	existing := m.Clusters
	projectMemory(&m, d)
	saved := make(map[string]bool, len(existing))
	for _, cl := range existing {
		saved[cl.ID] = true
	}
	m.Clusters = slices.DeleteFunc(m.Clusters, func(c MemoryCluster) bool { return !saved[c.ID] })
	revision := m.Revision
	if patch != nil {
		if !validStudyID(card) || len(bytes.TrimSpace(patch)) == 0 || bytes.TrimSpace(patch)[0] != '{' {
			return empty, ErrStudyInvalid
		}
		c := m.Cards[card]
		decoder := json.NewDecoder(bytes.NewReader(patch))
		decoder.DisallowUnknownFields()
		if err = decoder.Decode(&c); err != nil {
			return empty, ErrStudyInvalid
		}
		c.UpdatedAt = time.Now().Unix()
		if c.Mastery == "" {
			c.Mastery = "unknown"
		}
		m.Cards[card] = c
	} else {
		if next.Revision != m.Revision {
			return empty, ErrStudyConflict
		}
		m = *next
		m.Brief.UpdatedAt = time.Now().Unix()
	}
	if err = validateMemory(m, d, h.CanonicalID); err != nil {
		return empty, err
	}
	m.Revision = revision + 1
	if err = writeMemory(h, m); err != nil {
		return empty, err
	}
	l.refreshCanvasIndex(ctx, h, &d)
	return l.projectCanvasMemory(ctx, h, d, m)
}

func (l *Library) projectCanvasMemory(ctx context.Context, h CanvasHandle, d StudyDocument, m StudyMemory) (StudyMemory, error) {
	projectMemory(&m, d)
	m.SourceExcerpts = nil
	visible := make(map[string]bool, len(d.Layers))
	for _, layer := range d.Layers {
		visible[layer.ID] = layer.Visible
	}
	for _, c := range d.Objects {
		if !visible[c.Layer] || !c.externalNote() {
			continue
		}
		n, err := l.cardNote(ctx, h, c)
		if errors.Is(err, sql.ErrNoRows) {
			continue
		}
		if err != nil {
			return StudyMemory{}, err
		}
		if m.SourceExcerpts == nil {
			m.SourceExcerpts = make(map[string]string)
		}
		excerpt := n.Body
		count := 0
		for offset := range excerpt {
			if count == 240 {
				excerpt = excerpt[:offset]
				break
			}
			count++
		}
		m.SourceExcerpts[c.ID] = excerpt
	}
	return m, nil
}

func writeMemory(h CanvasHandle, m StudyMemory) error {
	m.SourceExcerpts = nil
	b, err := json.Marshal(m)
	if err != nil {
		return err
	}
	if len(b) > 4<<20 {
		return ErrStudyLimit
	}
	return writeStudyBytes(h.Root, h.Dir+"/study-memory.json", b)
}
