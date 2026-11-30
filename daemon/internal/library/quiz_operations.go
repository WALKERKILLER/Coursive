package library

import (
	"context"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"os"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/store"
)

const quizOperationSchema = "coursive/quiz-creation@1"

var ErrQuizOperationUnavailable = errors.New("原练习已删除或尚未同步")
var ErrQuizOperationIncomplete = errors.New("练习的操作记录尚未同步")

type quizCreation struct {
	Schema  string `json:"schema"`
	QuizID  string `json:"quiz_id"`
	Request string `json:"request_sha256"`
}

func quizOperationQuizID(operation string) (string, error) {
	if len(operation) < 6 || len(operation) > 80 {
		return "", ErrStudyInvalid
	}
	for _, ch := range operation {
		if (ch < 'a' || ch > 'z') && (ch < '0' || ch > '9') {
			return "", ErrStudyInvalid
		}
	}
	return "agent-quiz-" + materialHash([]byte(operation)), nil
}

func quizCreationPath(quizID string) string { return quizDir + "/operations/" + quizID + ".json" }

func readQuizCreation(ctx context.Context, root *os.Root, quizID string) (quizCreation, error) {
	var receipt quizCreation
	if _, err := readLibraryJSON(ctx, root, quizCreationPath(quizID), 4096, &receipt); err != nil {
		return receipt, err
	}
	if receipt.Schema != quizOperationSchema || receipt.QuizID != quizID || len(receipt.Request) != 64 {
		return receipt, ErrStudyInvalid
	}
	if _, err := hex.DecodeString(receipt.Request); err != nil {
		return receipt, ErrStudyInvalid
	}
	return receipt, nil
}

// QuizOperationCreated reads the receipt even if the student removed the quiz.
func (l *Library) QuizOperationCreated(ctx context.Context, operation string) (bool, error) {
	id, err := quizOperationQuizID(operation)
	if err != nil {
		return false, err
	}
	l.mirrorMu.Lock()
	defer l.mirrorMu.Unlock()
	if err = l.recoverMirrors(ctx); err != nil {
		return false, err
	}
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return false, err
	}
	defer root.Close()
	_, err = readQuizCreation(ctx, root, id)
	if errors.Is(err, os.ErrNotExist) {
		return false, l.checkVacantQuizOperation(ctx, root, id)
	}
	return err == nil, err
}

// SaveQuizOperation publishes a stable quiz and its receipt in the same
// mirror transaction. Duplicate requests return the existing set and attempts.
func (l *Library) SaveQuizOperation(ctx context.Context, operation string, q store.Quiz) (store.Quiz, bool, error) {
	var result store.Quiz
	id, err := quizOperationQuizID(operation)
	if err != nil || q.Source != "agent" {
		return result, false, ErrStudyInvalid
	}
	if err = l.prepareQuiz(ctx, &q); err != nil {
		return result, false, err
	}
	content, err := json.Marshal(store.Quiz{
		Source: q.Source, Title: q.Title, CourseID: q.CourseID, LectureID: q.LectureID,
		Difficulty: q.Difficulty, Questions: q.Questions,
	})
	if err != nil {
		return result, false, err
	}
	receipt := quizCreation{Schema: quizOperationSchema, QuizID: id, Request: materialHash(content)}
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
	previous, err := readQuizCreation(ctx, root, id)
	if err == nil {
		if previous != receipt {
			return result, false, ErrStudyConflict
		}
		result, err = l.Store.Quiz(ctx, id)
		if errors.Is(err, sql.ErrNoRows) {
			err = ErrQuizOperationUnavailable
		}
		return result, false, err
	}
	if !errors.Is(err, os.ErrNotExist) {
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
		return m.writeJSON(quizCreationPath(id), receipt, true)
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
		return ErrQuizOperationIncomplete
	} else if !errors.Is(err, os.ErrNotExist) {
		return err
	}
	if _, err := l.Store.Quiz(ctx, id); err == nil {
		return ErrQuizOperationIncomplete
	} else if !errors.Is(err, sql.ErrNoRows) {
		return err
	}
	return nil
}
