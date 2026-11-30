package library

import (
	"context"
	"database/sql"
	"errors"
	"os"

	"github.com/walkerkiller/coursive/daemon/internal/store"
)

// ScheduleOperationResult identifies the row selected when the card settled.
type ScheduleOperationResult struct {
	ID        string
	Duplicate bool
	Created   bool
}

// The receipt hashes the caller's request independently of derived schedule
// fields and of later changes to the indexed row schema.
type scheduleOperationRequest struct {
	Kind, Title, Detail, DueDate, DueTime, CourseID, LectureID, Quote string
	TMs                                                               int64
}

func (l *Library) ScheduleOperationCreated(ctx context.Context, key string) (bool, error) {
	op, err := newCreationOperation("schedule", key)
	if err != nil {
		return false, err
	}
	return l.creationStatus(ctx, op, l.checkVacantScheduleOperation)
}

// SaveScheduleOperation records the row created or matched for the card. A
// replay returns that ID even if the row was later edited or removed.
func (l *Library) SaveScheduleOperation(ctx context.Context, key string, input store.ScheduleItem, courseID string, external []store.ScheduleItem) (ScheduleOperationResult, error) {
	op, err := newCreationOperation("schedule", key)
	if err != nil || input.Source != "agent" || input.ID != "" {
		return ScheduleOperationResult{}, ErrStudyInvalid
	}
	receipt, err := op.receipt(scheduleOperationRequest{
		Kind: input.Kind, Title: input.Title, Detail: input.Detail, DueDate: input.DueDate, DueTime: input.DueTime,
		CourseID: input.CourseID, LectureID: input.LectureID, Quote: input.Quote, TMs: input.TMs,
	})
	if err != nil {
		return ScheduleOperationResult{}, err
	}
	l.mirrorMu.Lock()
	defer l.mirrorMu.Unlock()
	if err := l.recoverMirrors(ctx); err != nil {
		return ScheduleOperationResult{}, err
	}
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return ScheduleOperationResult{}, err
	}
	defer root.Close()
	saved, err := op.read(ctx, root)
	switch {
	case err == nil:
		if receipt.Request != saved.Request {
			return ScheduleOperationResult{}, ErrStudyConflict
		}
		if saved.MatchedID != "" {
			return ScheduleOperationResult{ID: saved.MatchedID, Duplicate: true}, nil
		}
		return ScheduleOperationResult{ID: op.id}, nil
	case !errors.Is(err, os.ErrNotExist):
		return ScheduleOperationResult{}, err
	}
	if err := l.checkVacantScheduleOperation(ctx, root, op.id); err != nil {
		return ScheduleOperationResult{}, err
	}
	input.ID, input.CourseID = op.id, courseID
	result, duplicate, err := l.createScheduleLocked(ctx, input, external, &receipt)
	if err != nil {
		return ScheduleOperationResult{}, err
	}
	return ScheduleOperationResult{ID: result.ID, Duplicate: duplicate, Created: !duplicate}, nil
}

func (l *Library) checkVacantScheduleOperation(ctx context.Context, root *os.Root, id string) error {
	if _, err := l.Store.ScheduleItem(ctx, id); err == nil {
		return ErrCreationIncomplete
	} else if !errors.Is(err, sql.ErrNoRows) {
		return err
	}
	var file scheduleFile
	if _, err := readLibraryJSON(ctx, root, scheduleSnapshot, 0, &file); errors.Is(err, os.ErrNotExist) {
		return nil
	} else if err != nil {
		return err
	}
	for _, item := range file.Items {
		if item.ID == id {
			return ErrCreationIncomplete
		}
	}
	return nil
}
