package legacy

import (
	"bufio"
	"encoding/json"
	"errors"
	"fmt"
	"io/fs"
	"strings"

	"github.com/walkerkiller/coursive/daemon/internal/spaces"
	"github.com/walkerkiller/coursive/daemon/internal/vault"
)

type sessionMeta struct {
	Course string `json:"course_id"`
	Canvas string `json:"canvas_id"`
}

func (t *Tree) sessions() (map[string]sessionMeta, error) {
	var out map[string]sessionMeta
	if err := spaces.Read(t.Source("agent/sessions-meta.json"), "agent/sessions-meta.json", &out); err != nil && !errors.Is(err, fs.ErrNotExist) {
		return nil, err
	}
	return out, nil
}

func (t *Tree) session(file File, owners map[string]sessionMeta) (Target, error) {
	f, err := vault.OpenFile(t.Source(file.Name), file.Name)
	if err != nil {
		return Target{}, err
	}
	defer f.Close()
	reader := bufio.NewScanner(f)
	reader.Buffer(nil, 1<<20)
	var header struct{ Type, ID string }
	if !reader.Scan() || json.Unmarshal(reader.Bytes(), &header) != nil || header.Type != "session" || strings.TrimSpace(header.ID) == "" {
		return Target{}, fmt.Errorf("invalid session header %q", file.Name)
	}
	meta := owners[header.ID]
	s := t.Personal
	if course := t.Spaces["course:"+meta.Course]; course != nil {
		s = course
	}
	var b *Board
	if meta.Canvas != "" {
		for dir, candidate := range t.Boards {
			if candidate.Canvas.ID == meta.Canvas {
				s, b = t.Owners[dir], candidate
				break
			}
		}
		if b == nil {
			return Target{}, fmt.Errorf("unresolved session canvas %q", meta.Canvas)
		}
	}
	chat := &spaces.Conversation{ID: header.ID, SpaceID: s.ID, CanvasID: meta.Canvas, Kind: "assistant"}
	return Target{File: file, To: chat.Dir(t.Format, *s) + "/turns.jsonl", Role: "session", Space: s, Board: b, Chat: chat}, nil
}
