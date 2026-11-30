package library

import (
	"context"
	"os"

	"github.com/walkerkiller/coursive/daemon/internal/store"
)

const scheduleSnapshot = "schedule.json"

func (l *Library) CreateScheduleItem(ctx context.Context, item store.ScheduleItem, external []store.ScheduleItem) (store.ScheduleItem, bool, error) {
	var out store.ScheduleItem
	var duplicate bool
	err := l.changeSchedule(ctx, func(token string, publish func([]store.ScheduleItem) error) error {
		var err error
		out, duplicate, err = l.Store.CreateScheduleItemMirrored(ctx, token, item, external, publish)
		return err
	})
	return out, duplicate, err
}

func (l *Library) SaveScheduleItem(ctx context.Context, item store.ScheduleItem, before *store.ScheduleItem) error {
	return l.changeSchedule(ctx, func(token string, publish func([]store.ScheduleItem) error) error {
		return l.Store.SaveScheduleItemMirrored(ctx, token, item, before, publish)
	})
}

func (l *Library) DeleteScheduleItem(ctx context.Context, id string, before *store.ScheduleItem) error {
	return l.changeSchedule(ctx, func(token string, publish func([]store.ScheduleItem) error) error {
		return l.Store.DeleteScheduleItemMirrored(ctx, token, id, before, publish)
	})
}

// Local edits publish the full schedule before SQLite commits.
func (l *Library) changeSchedule(ctx context.Context, change func(string, func([]store.ScheduleItem) error) error) error {
	l.mirrorMu.Lock()
	defer l.mirrorMu.Unlock()
	if err := l.recoverMirrors(ctx); err != nil {
		return err
	}
	m := l.beginMirror()
	err := change(m.token(), func(items []store.ScheduleItem) error {
		return m.publishJSON(scheduleSnapshot, map[string]any{"schema": "coursive/schedule@1", "items": items})
	})
	m.finish(ctx, err)
	return err
}

func (l *Library) reindexSchedule(ctx context.Context) int {
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return 0
	}
	defer root.Close()
	var f struct {
		Items []store.ScheduleItem `json:"items"`
	}
	if _, err := readLibraryJSON(ctx, root, scheduleSnapshot, 0, &f); err != nil {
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
