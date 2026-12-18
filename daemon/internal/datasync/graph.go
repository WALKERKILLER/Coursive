package datasync

import (
	"fmt"
	"io"
	"os"
	"path"
	"slices"
	"strings"

	"github.com/walkerkiller/coursive/daemon/internal/spaces"
)

func validateGraph(id string, files map[string]folderEntry, source func(string) string) error {
	records := map[string]map[string]bool{}
	for p, v := range files {
		if v.Deleted != 0 || !strings.HasPrefix(p, "library/spaces/") {
			continue
		}
		parts := strings.Split(strings.TrimPrefix(p, "library/"), "/")
		if !libraryFile(strings.Join(parts, "/"), true) {
			return fmt.Errorf("invalid graph path %s", p)
		}
		add := func(dir, key string) {
			if records[dir] == nil {
				records[dir] = map[string]bool{}
			}
			records[dir][key] = true
		}
		add("spaces", parts[1])
		if parts[2] == "canvases" || parts[2] == "conversations" {
			add(strings.Join(parts[:3], "/"), parts[3])
		}
	}
	walk := func(dir, leaf string, fn func(string) error) error {
		var names []string
		for k := range records[dir] {
			names = append(names, path.Join(dir, k, leaf))
		}
		slices.Sort(names)
		for _, name := range names {
			if err := fn(name); err != nil {
				return fmt.Errorf("%s: %w", name, err)
			}
		}
		return nil
	}
	read := func(name string, out any) error {
		p := "library/" + name
		if v, ok := files[p]; !ok || v.Deleted != 0 {
			return fmt.Errorf("missing owner %s", p)
		}
		return ReadFolderIndex(source(p), out)
	}
	g, err := spaces.Validate(spaces.Format{LibraryID: id, Version: spaces.Version}, read, walk)
	if err != nil {
		return err
	}
	for _, m := range g.Materials {
		name := "library/" + g.Spaces[m.SpaceID].Dir() + "/" + m.Path
		entry, ok := files[name]
		if (!ok || entry.Deleted != 0) && isVideo(name) {
			continue
		}
		if !ok || entry.Deleted != 0 || entry.Hash != m.Hash || entry.Size != m.Size {
			return fmt.Errorf("unresolved material %s", name)
		}
	}
	for _, c := range g.Conversations {
		file := "tree.json"
		if c.Kind == "assistant" {
			file = "turns.jsonl"
		}
		name := "library/" + c.Dir(g.Format, g.Spaces[c.SpaceID]) + "/" + file
		if v, ok := files[name]; !ok || v.Deleted != 0 {
			return fmt.Errorf("missing conversation %s", name)
		}
		if c.Kind == "assistant" {
			f, err := os.Open(source(name))
			if err != nil {
				return err
			}
			raw, err := io.ReadAll(io.LimitReader(f, spaces.AssistantLimit+1))
			f.Close()
			if err != nil {
				return err
			}
			if err = spaces.ValidateAssistantLog(c.ID, raw); err != nil {
				return fmt.Errorf("invalid transcript %s: %w", name, err)
			}
		}
	}
	return nil
}
