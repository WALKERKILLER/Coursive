package library

import (
	"context"
	"encoding/json"
	"fmt"
	"os"

	"github.com/walkerkiller/coursive/daemon/internal/store"
)

const scheduleSnapshot = "schedule.json"

func (l *Library) SaveScheduleItem(ctx context.Context, item store.ScheduleItem, before *store.ScheduleItem) error {
	return l.changeSchedule(ctx, func(token string, publish func([]store.ScheduleItem) error) error {
		return l.Store.SaveScheduleItemMirrored(ctx, token, item, before, publish)
	})
}

func (l *Library) DeleteScheduleItem(ctx context.Context, id string) error {
	return l.changeSchedule(ctx, func(token string, publish func([]store.ScheduleItem) error) error {
		return l.Store.DeleteScheduleItemMirrored(ctx, token, id, publish)
	})
}

// Local edits publish the full schedule before SQLite commits.
func (l *Library) changeSchedule(ctx context.Context, change func(string, func([]store.ScheduleItem) error) error) error {
	l.mirrorMu.Lock()
	defer l.mirrorMu.Unlock()
	if err := l.recoverMirrors(ctx); err != nil {
		return err
	}
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return err
	}
	defer root.Close()
	m := l.beginMirror()
	err = change(m.token(), func(items []store.ScheduleItem) error {
		before, err := mirrorFileBytes(root, scheduleSnapshot)
		if err != nil {
			return fmt.Errorf("无法读取日程文件: %w", err)
		}
		raw, err := json.MarshalIndent(map[string]any{"schema": "coursive/schedule@1", "items": items}, "", "  ")
		if err != nil {
			return err
		}
		return m.replaceRooted(root, scheduleSnapshot, before, append(raw, '\n'))
	})
	m.finish(ctx, err)
	return err
}

func (l *Library) reindexSchedule(ctx context.Context) int {
	b, err := os.ReadFile(l.Abs(scheduleSnapshot))
	if err != nil {
		return 0
	}
	var f struct {
		Items []store.ScheduleItem `json:"items"`
	}
	if json.Unmarshal(b, &f) != nil {
		return 0
	}
	n := 0
	for _, it := range f.Items {
		if it.ID != "" && it.DueDate != "" && l.Store.PutScheduleItem(ctx, it) == nil {
			n++
		}
	}
	return n
}
