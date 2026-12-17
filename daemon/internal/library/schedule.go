package library

import (
	"context"
	"encoding/json"

	"github.com/walkerkiller/coursive/daemon/internal/store"
)

type scheduleFile struct {
	Schema string               `json:"schema"`
	Items  []store.ScheduleItem `json:"items"`
}

func (l *Library) CreateScheduleItem(ctx context.Context, item store.ScheduleItem, external []store.ScheduleItem) (store.ScheduleItem, bool, error) {
	l.mirrorMu.Lock()
	defer l.mirrorMu.Unlock()
	if err := l.recoverMirrors(ctx); err != nil {
		return store.ScheduleItem{}, false, err
	}
	return l.createScheduleLocked(ctx, item, external, nil, false)
}

func (l *Library) createScheduleLocked(ctx context.Context, item store.ScheduleItem, external []store.ScheduleItem, receipt *creationReceipt, recordPostimage bool) (store.ScheduleItem, bool, error) {
	m := l.beginMirror()
	publish := m.publishSchedule
	var recordMatch func(store.ScheduleItem) error
	if receipt != nil {
		publish = func(items []store.ScheduleItem) error {
			if recordPostimage {
				for _, row := range items {
					if row.ID == receipt.EntityID {
						receipt.ScheduleHash = scheduleRowHash(row)
						break
					}
				}
				if len(receipt.ScheduleHash) != 64 {
					return ErrCreationIncomplete
				}
			}
			if err := m.publishSchedule(items); err != nil {
				return err
			}
			return m.writeJSON(receipt.path(), receipt, true)
		}
		recordMatch = func(matched store.ScheduleItem) error {
			if len(matched.ID) > maxScheduleMatchIDBytes {
				return ErrStudyInvalid
			}
			alias := *receipt
			alias.MatchedID = matched.ID
			alias.ScheduleHash = ""
			return m.writeJSON(alias.path(), alias, true)
		}
	}
	result, duplicate, err := l.Store.CreateScheduleItemMirrored(ctx, m.token(), item, external, publish, recordMatch)
	m.finish(ctx, err)
	return result, duplicate, err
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
	err := change(m.token(), m.publishSchedule)
	m.finish(ctx, err)
	return err
}

func (m *mirrorTx) publishSchedule(items []store.ScheduleItem) error {
	g := m.l.Native.Snapshot()
	bySpace := map[string][]json.RawMessage{}
	for _, item := range items {
		s, ok := g.Course(item.CourseID)
		if !ok {
			s = g.Personal()
		}
		raw, err := json.Marshal(item)
		if err != nil {
			return err
		}
		bySpace[s.ID] = append(bySpace[s.ID], raw)
	}
	var err error
	m.catalogCommit, err = m.l.Native.PrepareSchedules(bySpace, m.publishJSON)
	return err
}

func (l *Library) reindexSchedule(ctx context.Context) int {
	var f scheduleFile
	for _, s := range l.Native.Snapshot().Spaces {
		for _, raw := range s.Schedule {
			var item store.ScheduleItem
			if json.Unmarshal(raw, &item) == nil {
				f.Items = append(f.Items, item)
			}
		}
	}
	n := 0
	for _, it := range f.Items {
		if ctx.Err() != nil {
			break
		}
		if it.ID != "" && it.DueDate != "" && l.Store.PutScheduleItem(ctx, it) == nil {
			n++
		}
	}
	return n
}

func (l *Library) ImportCalendar(ctx context.Context, rows []store.ScheduleItem, expected string) (store.CalendarReview, error) {
	review, e := l.Store.CalendarPreview(ctx, rows)
	if e != nil || expected == "" {
		return review, e
	}
	if expected != review.Token {
		if applied, err := l.Store.CalendarApplied(ctx, expected, review.Token); err != nil || applied {
			return review, err
		}
		return review, store.ErrScheduleChanged
	}
	for _, change := range review.Changes {
		if change.Action == "add" || change.Action == "update" {
			err := l.changeSchedule(ctx, func(token string, publish func([]store.ScheduleItem) error) error {
				return l.Store.ApplyCalendar(ctx, token, rows, expected, publish)
			})
			if err == store.ErrScheduleChanged {
				// Another identical request may have won the transaction.
				current, e := l.Store.CalendarPreview(ctx, rows)
				if e != nil {
					return review, e
				}
				if applied, e := l.Store.CalendarApplied(ctx, expected, current.Token); e != nil || applied {
					return current, e
				}
			}
			return review, err
		}
	}
	return review, nil
}
