package datasync

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"reflect"
	"time"
)

// SetSessionMetadata applies one host edit after any sync or restore that can
// replace this file. A client that disconnected while waiting cannot write.
func (s *Service) SetSessionMetadata(ctx context.Context, id string, entry map[string]any) error {
	s.runMu.Lock()
	defer s.runMu.Unlock()
	if err := ctx.Err(); err != nil {
		return err
	}
	_, err := s.editSessionMetadata(func(meta map[string]map[string]any) (bool, error) {
		if reflect.DeepEqual(meta[id], entry) {
			return false, nil
		}
		if entry == nil {
			delete(meta, id)
		} else {
			meta[id] = entry
		}
		return true, nil
	})
	return err
}

// MergeSessionMetadata installs validated incoming course indexes. Ordinary
// chats and sessions that the owner moved to another course keep their scope.
func (s *Service) MergeSessionMetadata(indexes map[string]string) (bool, error) {
	if len(indexes) == 0 {
		return false, nil
	}
	return s.editSessionMetadata(func(meta map[string]map[string]any) (bool, error) {
		changed := false
		for course, path := range indexes {
			entries, err := ReadFolderSessionMetadata(path)
			if err != nil {
				return false, err
			}
			for id, entry := range entries {
				if entry["course_id"] != course {
					return false, fmt.Errorf("session index does not belong to course %q", course)
				}
				old, found := meta[id]
				if found && old["course_id"] != course {
					continue
				}
				if !reflect.DeepEqual(old, entry) {
					meta[id] = entry
					changed = true
				}
			}
		}
		return changed, nil
	})
}

func (s *Service) editSessionMetadata(edit func(map[string]map[string]any) (bool, error)) (bool, error) {
	s.sessionIndexMu.Lock()
	defer s.sessionIndexMu.Unlock()
	path := filepath.Join(s.Roots.Data, "agent", "sessions-meta.json")
	if err := safeWorkingPath(path, s.Roots.Data); err != nil {
		return false, err
	}
	meta, err := ReadFolderSessionMetadata(path)
	if errors.Is(err, os.ErrNotExist) {
		meta = map[string]map[string]any{}
	} else if err != nil {
		return false, err
	}
	changed, err := edit(meta)
	if err != nil || !changed {
		return false, err
	}
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return false, err
	}
	raw, err := json.Marshal(meta)
	if err != nil {
		return false, err
	}
	if int64(len(raw)) > folderRecordLimit {
		return false, errors.New("session index exceeds the sync size limit")
	}
	err = writeFile(path, time.Time{}, func(f *os.File) error {
		if _, err := f.Write(raw); err != nil {
			return err
		}
		return f.Sync()
	})
	return err == nil, err
}

// WithCourseReview serializes delivery with a course restore or session edit.
// The host serializes local preference updates with the same delivery.
func (s *Service) WithCourseReview(ctx context.Context, session, course string, stage func() error) (bool, error) {
	s.runMu.Lock()
	defer s.runMu.Unlock()
	if err := ctx.Err(); err != nil {
		return false, err
	}
	root, err := os.OpenRoot(s.Roots.Data)
	if err != nil {
		return false, err
	}
	defer root.Close()
	readIndex := func(rel string, dest any) error {
		if err := safeWorkingPath(filepath.Join(s.Roots.Data, rel), s.Roots.Data); err != nil {
			return err
		}
		st, err := root.Lstat(rel)
		if err != nil {
			return err
		}
		if !st.Mode().IsRegular() {
			return errors.New("invalid course review index")
		}
		f, err := root.Open(rel)
		if err != nil {
			return err
		}
		defer f.Close()
		return decodeFolderIndex(f, dest)
	}
	var settings struct {
		Memory struct {
			Auto  bool `json:"auto"`
			Learn bool `json:"learn_from_courses"`
		} `json:"memory"`
	}
	settings.Memory.Auto = true // Same default as the resident bot for older files.
	if err := readIndex("agent/bot/bot.json", &settings); err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return false, nil
		}
		return false, err
	}
	if !settings.Memory.Auto || !settings.Memory.Learn {
		return false, nil
	}
	var meta map[string]struct {
		Kind   string `json:"kind"`
		Course string `json:"course_id"`
	}
	err = readIndex("agent/sessions-meta.json", &meta)
	if errors.Is(err, os.ErrNotExist) {
		return false, nil
	}
	if err != nil {
		return false, err
	}
	if meta[session].Kind != "course" || meta[session].Course != course {
		return false, nil
	}
	return true, stage()
}
