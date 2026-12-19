package legacy

import (
	"encoding/json"
	"fmt"
	"path"
	"regexp"
	"strconv"
	"strings"

	"github.com/walkerkiller/coursive/daemon/internal/spaces"
)

type Target struct {
	File
	To    string               `json:"to"`
	Role  string               `json:"role"`
	Space *spaces.Space        `json:"-"`
	Board *Board               `json:"-"`
	Chat  *spaces.Conversation `json:"-"`
}

func Media(name string) bool {
	switch strings.ToLower(path.Ext(name)) {
	case ".mp4", ".mov", ".m4v", ".webm", ".mkv", ".avi", ".mp3", ".aac", ".m4a", ".opus", ".flac", ".wav", ".jpg", ".jpeg", ".png", ".pdf", ".webp", ".gif":
		return true
	}
	return false
}

// Deleted files and conflict copies can name cards that no longer exist.
// Keep their exact bytes and original ledger path outside live replication.
func recovery(name string) bool {
	return strings.HasPrefix(name, ".sync-trash/") || strings.HasPrefix(name, ".sync-conflicts/")
}

var localRecord = regexp.MustCompile(`^(study-reading/[a-f0-9]{64}/[a-f0-9]{12}|study-drafts/[a-f0-9]{32}|study-memory)\.json$`)

func (t *Tree) Plan() ([]Target, error) {
	sessions, err := t.sessions()
	if err != nil {
		return nil, err
	}
	targets := make([]Target, 0, len(t.Files))
	media := map[string]spaces.Material{}
	paths := map[string]spaces.MaterialPaths{}
	assigned := map[string]spaces.Material{}
	slideNumbers := map[string]int{}
	for _, file := range t.Files {
		if recovery(file.Name) || !strings.HasSuffix(file.Name, "/slides/index.json") {
			continue
		}
		var slides struct {
			Items []struct {
				Idx  int
				File string
			}
		}
		if err := spaces.Read(t.Root, file.Name, &slides); err != nil {
			return nil, err
		}
		for _, item := range slides.Items {
			slideNumbers[path.Join(path.Dir(file.Name), item.File)] = item.Idx
		}
	}
	for _, file := range t.Files {
		name := file.Name
		s, board := t.Owner(name)
		if paths[s.ID] == nil {
			paths[s.ID] = spaces.NewMaterialPaths(*s)
		}
		target := Target{File: file, Space: s, Board: board}
		var local, dir string
		if board != nil {
			local = strings.TrimPrefix(name, board.Dir+"/")
			dir = board.Canvas.Dir(*s)
		}
		switch {
		case recovery(name) || strings.HasPrefix(local, "study-canvas.pre-v") || strings.HasSuffix(local, ".pre-v2.json"):
			target.Role, target.To = "recovery", "migration/recovery/"+spaces.Key(t.Format.LibraryID, "recovery", name)
		case localRecord.MatchString(local):
			target.Role, target.To = "record", dir+"/"+local
		case t.Metadata[name] != "":
			target.Role, target.To = "metadata", t.Metadata[name]
		case name == "library.db" || name == "device.db" || name == "learning.db" || strings.HasSuffix(name, ".db-wal"):
			target.Role, target.To = "database", name
		case strings.HasPrefix(local, "study-parts/"):
			target.Role, target.To = "history", dir+"/study-parts"
		case local == "study-canvas.json":
			target.Role, target.To = "single", dir+"/study-parts"
		case strings.HasPrefix(local, "study-conversations/") && strings.HasSuffix(local, ".json") && !strings.HasSuffix(local, ".pre-v2.json"):
			var header struct{ ID string }
			if err := spaces.Read(t.Root, name, &header); err != nil {
				return nil, err
			}
			if header.ID == "" {
				return nil, fmt.Errorf("conversation without identity %s", name)
			}
			target.Chat = &spaces.Conversation{ID: header.ID, SpaceID: s.ID, CanvasID: board.Canvas.ID, Kind: "canvas"}
			target.Role, target.To = "chat", target.Chat.Dir(t.Format, *s)+"/tree.json"
		case strings.HasPrefix(local, "study-drafts/") || strings.HasPrefix(local, "desk-drafts/") || strings.HasPrefix(local, "study-conversations/"):
			target.Role, target.To = "record", dir+"/drafts/"+spaces.Key(t.Format.LibraryID, "draft", local)+path.Ext(local)
		case strings.HasPrefix(name, "agent/sessions/") && strings.HasSuffix(name, ".jsonl"):
			target, err = t.session(file, sessions)
			if err != nil {
				return nil, err
			}
		// Creation receipts and the generated guide keep their root paths in
		// v5; they are not the learner's materials.
		case strings.HasPrefix(name, "agent/") || strings.HasPrefix(name, "data/profile/") || strings.HasPrefix(name, "creation-receipts/") || name == "README.md":
			target.Role, target.To = "record", name
		case name == "schedule.json":
			target.Role, target.To = "schedule", s.Dir()+"/space.json"
		case strings.HasSuffix(name, ".md") && (strings.HasPrefix(name, "notes/") || strings.Contains(name, "/notes/")):
			target.Role, target.To = "record", s.Dir()+"/"+paths[s.ID].Allocate("notes", name, file.Hash)
			t.Links.Aliases["file/"+name] = spaces.URI("space", s.ID)
		case strings.HasPrefix(name, "quizzes/"):
			var q struct {
				Quiz struct {
					Course string `json:"course_id"`
				}
			}
			if err := spaces.Read(t.Root, name, &q); err != nil {
				return nil, err
			}
			if owner := t.Spaces["course:"+q.Quiz.Course]; owner != nil {
				s = owner
			}
			target.Space = s
			target.Role, target.To = "record", s.Dir()+"/"+name
		case strings.HasPrefix(name, "activity/") || name == "activity.json":
			target.Role, target.To = "record", s.Dir()+"/"+name
		case strings.Contains(name, "/canvas-material-receipts/"):
			target.Role, target.To = "receipt", "migration/receipts/"+spaces.Key(t.Format.LibraryID, "receipt", name)+".json"
		default:
			target.Role = "material"
			key := s.ID + "/" + file.Hash
			m, exists := media[key]
			if !exists {
				id := spaces.Key(t.Format.LibraryID, "material", name)
				folder := ""
				if board != nil {
					folder = board.Canvas.Key
				}
				rel := paths[s.ID].Allocate(folder, name, file.Hash)
				m = spaces.Material{SpaceID: s.ID, ID: id, Path: rel, Size: file.Size, Hash: file.Hash}
				if old, ok := assigned[s.Dir()+"/"+rel]; ok {
					m = old
					target.Role = "duplicate"
				} else {
					assigned[s.Dir()+"/"+rel] = m
					s.Materials = append(s.Materials, m)
				}
				if Media(name) {
					media[key] = m
				}
			} else {
				target.Role = "duplicate"
			}
			target.To = s.Dir() + "/" + m.Path
			t.Paths[name] = m
			ref := spaces.URI("material", m.ID)
			t.Links.Aliases["file/"+name] = ref
			if board != nil && board.Lecture != "" {
				lec := board.Lecture
				switch {
				case strings.HasPrefix(local, "courseware/"):
					for _, alias := range []string{name, local, strings.TrimPrefix(local, "courseware/")} {
						t.Links.Aliases["courseware/"+lec+"?file="+alias] = ref
					}
				case strings.HasPrefix(local, "slides/"):
					index := slideNumbers[name]
					if index == 0 {
						index, _ = strconv.Atoi(strings.TrimSuffix(path.Base(local), path.Ext(local)))
					}
					if index > 0 {
						t.Links.Aliases["slide/"+lec+"/"+strconv.Itoa(index)] = ref
					}
				case local == "video.mp4" || strings.HasPrefix(local, "video."):
					t.Links.Aliases["lecture/"+lec] = ref
				}
			}
		}
		targets = append(targets, target)
	}
	for _, b := range t.Boards {
		if b.Lecture != "" && t.Links.Aliases["lecture/"+b.Lecture] == "" {
			t.Links.Aliases["lecture/"+b.Lecture] = spaces.URI("canvas", b.Canvas.ID)
		}
	}
	if err := t.bindSources(); err != nil {
		return nil, err
	}
	if err := t.repairLinks(targets); err != nil {
		return nil, err
	}
	return targets, t.indexCaptures(targets)
}

func (t *Tree) AddSchedule(data []byte) error {
	var schedule struct{ Items []json.RawMessage }
	if err := json.Unmarshal(data, &schedule); err != nil {
		return err
	}
	if schedule.Items == nil {
		return fmt.Errorf("missing schedule items")
	}
	for _, item := range schedule.Items {
		var header struct {
			Course string `json:"course_id"`
		}
		if err := json.Unmarshal(item, &header); err != nil {
			return err
		}
		s := t.Spaces["course:"+header.Course]
		if s == nil {
			s = t.Personal
		}
		s.Schedule = append(s.Schedule, item)
	}
	return nil
}
