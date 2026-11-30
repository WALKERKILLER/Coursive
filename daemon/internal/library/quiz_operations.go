package library

import (
	"context"
	"database/sql"
	"errors"
	"os"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/store"
)

// QuizOperationCreated reads the receipt even if the student removed the quiz.
func (l *Library) QuizOperationCreated(ctx context.Context, operation string) (bool, error) {
	op, err := newCreationOperation("quiz", operation)
	if err != nil {
		return false, err
	}
	return l.creationStatus(ctx, op, l.checkVacantQuizOperation)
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
	l.mirrorMu.Lock()
	defer l.mirrorMu.Unlock()
	if err = l.recoverMirrors(ctx); err != nil {
		return result, false, err
	}
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return result, false, err
	}
	defer root.Close()
	matched, err := op.match(ctx, root, receipt)
	if err != nil {
		return result, false, err
	}
	if matched {
		result, err = l.Store.Quiz(ctx, id)
		if errors.Is(err, sql.ErrNoRows) {
			err = ErrCreationUnavailable
		}
		return result, false, err
	}
	if err := l.checkVacantQuizOperation(ctx, root, id); err != nil {
		return result, false, err
	}
	q.ID, q.CreatedAt = id, time.Now().Unix()
	m := l.beginMirror()
	err = l.Store.PutQuizMirrored(ctx, m.token(), q, func(saved store.Quiz, attempts []store.QuizAttempt) error {
		if err := m.writeJSON(quizFile(id), quizSnapshot(saved, attempts), true); err != nil {
			return err
		}
		return m.writeJSON(op.path(), receipt, true)
	})
	m.finish(ctx, err)
	if err != nil {
		return result, false, err
	}
	result, err = l.Store.Quiz(ctx, id)
	return result, true, err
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
