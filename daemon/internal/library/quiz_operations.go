package library

import (
	"context"
	"database/sql"
	"errors"
	"os"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/store"
)

func (l *Library) QuizOperationCreated(ctx context.Context, operation string) (bool, error) {
	op, err := newCreationOperation("quiz", operation)
	if err != nil {
		return false, err
	}
	id, err := l.creationTarget(ctx, op, l.checkVacantQuizOperation)
	if err != nil || id == "" {
		return false, err
	}
	_, err = l.quizCreationItem(ctx, id)
	return err == nil, err
}

// SaveQuizOperation publishes a stable quiz and its receipt in the same
// mirror transaction. Duplicate requests return the existing set and attempts.
func (l *Library) SaveQuizOperation(ctx context.Context, operation string, q store.Quiz) (store.Quiz, bool, error) {
	var result store.Quiz
	op, err := newCreationOperation("quiz", operation)
	id := op.id
	if err != nil || q.Source != "agent" {
		return result, false, ErrStudyInvalid
	}
	if err = l.prepareQuiz(ctx, &q); err != nil {
		return result, false, err
	}
	receipt, err := op.receipt(store.Quiz{
		Source: q.Source, Title: q.Title, CourseID: q.CourseID, LectureID: q.LectureID,
		Difficulty: q.Difficulty, Questions: q.Questions,
	})
	if err != nil {
		return result, false, err
	}
	replay := func(saved creationReceipt) (store.Quiz, error) {
		return l.quizCreationItem(ctx, saved.EntityID)
	}
	return applyCreation(ctx, l, op, receipt, replay, func(root *os.Root) (store.Quiz, error) {
		if err := l.checkVacantQuizOperation(ctx, root, id); err != nil {
			return store.Quiz{}, err
		}
		q.ID, q.CreatedAt = id, time.Now().Unix()
		m := l.beginMirror()
		err := l.Store.PutQuizMirrored(ctx, m.token(), q, func(saved store.Quiz, attempts []store.QuizAttempt) error {
			if err := m.writeJSON(quizFile(id), quizSnapshot(saved, attempts), true); err != nil {
				return err
			}
			return m.writeJSON(op.path(), receipt, true)
		})
		m.finish(ctx, err)
		if err != nil {
			return store.Quiz{}, err
		}
		return l.Store.Quiz(ctx, id)
	})
}

func (l *Library) quizCreationItem(ctx context.Context, id string) (store.Quiz, error) {
	saved, err := l.Store.Quiz(ctx, id)
	if errors.Is(err, sql.ErrNoRows) {
		err = ErrCreationUnavailable
	}
	return saved, err
}

func (l *Library) checkVacantQuizOperation(ctx context.Context, root *os.Root, id string) error {
	if _, err := root.Lstat(quizFile(id)); err == nil {
		return ErrCreationIncomplete
	} else if !errors.Is(err, os.ErrNotExist) {
		return err
	}
	if _, err := l.Store.Quiz(ctx, id); err == nil {
		return ErrCreationIncomplete
	} else if !errors.Is(err, sql.ErrNoRows) {
		return err
	}
	return nil
}
