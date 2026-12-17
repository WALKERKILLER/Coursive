package library

import (
	"context"
	"database/sql"
	"errors"
	"io/fs"
	"os"
	"strings"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/canvas"
	"github.com/walkerkiller/coursive/daemon/internal/store"
)

// Quiz sets live in the index and are mirrored, with their attempts, to
// quizzes/<id>.json so that rebuilding the index from files keeps them.

const quizDir = "quizzes"

func (l *Library) quizFile(q store.Quiz) string {
	g := l.Native.Snapshot()
	s, ok := g.Course(q.CourseID)
	if !ok {
		if b, bound := g.Canvases[q.CanvasID]; bound {
			s = g.Spaces[b.SpaceID]
		} else {
			s = g.Personal()
		}
	}
	return s.Dir() + "/" + quizDir + "/" + q.ID + ".json"
}

// SaveQuiz validates and stores a new set; the course comes from the lecture.
func (l *Library) SaveQuiz(ctx context.Context, q store.Quiz) (store.Quiz, error) {
	if err := l.prepareQuiz(ctx, &q); err != nil {
		return q, err
	}
	q.ID, q.CreatedAt = NewID(), time.Now().Unix()
	l.commits.Lock()
	defer l.commits.Unlock()
	if err := l.recoverMirrors(ctx); err != nil {
		return q, err
	}
	m := l.beginMirror()
	err := l.Store.PutQuizMirrored(ctx, m.token(), q, l.quizMirror(m))
	m.finish(ctx, err)
	if err != nil {
		return q, err
	}
	return l.Store.Quiz(ctx, q.ID)
}

func (l *Library) prepareQuiz(ctx context.Context, q *store.Quiz) error {
	if err := store.ValidateQuiz(q); err != nil {
		return err
	}
	if q.LectureID != "" {
		lec, err := l.Store.Lecture(ctx, q.LectureID)
		if errors.Is(err, sql.ErrNoRows) {
			return store.QuizError("lecture_id 不存在")
		} else if err != nil {
			return err
		}
		q.CourseID = lec.CourseID
	}
	return nil
}

// AddQuizAttempt grades and records a finished attempt.
func (l *Library) AddQuizAttempt(ctx context.Context, quizID string, startedAt int64, answers []int) (store.QuizAttempt, error) {
	l.commits.Lock()
	defer l.commits.Unlock()
	if err := l.recoverMirrors(ctx); err != nil {
		return store.QuizAttempt{}, err
	}
	q, err := l.Store.Quiz(ctx, quizID)
	if err != nil {
		return store.QuizAttempt{}, err
	}
	correct, err := store.Grade(q, answers)
	if err != nil {
		return store.QuizAttempt{}, err
	}
	now := time.Now().Unix()
	if startedAt <= 0 || startedAt > now {
		startedAt = now
	}
	a := store.QuizAttempt{ID: NewID(), QuizID: quizID, StartedAt: startedAt, FinishedAt: now, Answers: answers, Correct: correct, Total: len(answers)}
	m := l.beginMirror()
	err = l.Store.PutQuizAttemptMirrored(ctx, m.token(), q, a, l.quizMirror(m))
	m.finish(ctx, err)
	return a, err
}

// DeleteQuiz deletes the set, its attempts and its file copy together: if
// the file cannot be removed nothing is deleted (reindex would bring the set
// back), and if the index then does not commit the file is restored (see
// mirror.go).
func (l *Library) DeleteQuiz(ctx context.Context, id string) error {
	l.commits.Lock()
	defer l.commits.Unlock()
	if err := l.recoverMirrors(ctx); err != nil {
		return err
	}
	q, err := l.Store.Quiz(ctx, id)
	if err != nil {
		return err
	}
	m := l.beginMirror()
	err = l.Store.DeleteQuizMirrored(ctx, m.token(), id, func() error { return m.publishJSON(l.quizFile(q), nil) })
	m.finish(ctx, err)
	return err
}

// quizMirror writes quizzes/<id>.json with the set and its attempts as part
// of m.
func (l *Library) quizMirror(m *mirrorTx) store.QuizMirror {
	return func(q store.Quiz, attempts []store.QuizAttempt) error {
		return m.publishJSON(l.quizFile(q), quizSnapshot(q, attempts))
	}
}

func quizSnapshot(q store.Quiz, attempts []store.QuizAttempt) map[string]any {
	q.Best, q.Last, q.LectureTitle = nil, nil, ""
	q.Count, q.Attempts = len(q.Questions), len(attempts)
	return map[string]any{"schema": "coursive/quiz@1", "quiz": q, "attempts": attempts}
}

func (l *Library) reindexQuizzes(ctx context.Context) int {
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return 0
	}
	defer root.Close()
	count := 0
	for _, s := range l.Native.Snapshot().Spaces {
		count += l.reindexQuizDir(ctx, root, s.Dir()+"/"+quizDir)
	}
	return count
}
func (l *Library) reindexQuizDir(ctx context.Context, root *os.Root, dir string) int {
	if err := canvas.CheckedLibraryDir(root, dir, false); err != nil {
		return 0
	}
	files, err := fs.ReadDir(root.FS(), dir)
	if err != nil {
		return 0
	}
	n := 0
	for _, entry := range files {
		if ctx.Err() != nil {
			break
		}
		id, isJSON := strings.CutSuffix(entry.Name(), ".json")
		if !isJSON || id == "" || !entry.Type().IsRegular() {
			continue
		}
		var f struct {
			Quiz     store.Quiz          `json:"quiz"`
			Attempts []store.QuizAttempt `json:"attempts"`
		}
		if _, err := readLibraryManifest(ctx, root, dir+"/"+entry.Name(), &f); err != nil || f.Quiz.ID != id || store.ValidateQuiz(&f.Quiz) != nil {
			continue
		}
		// Only attempts that belong to this set and grade to their stored
		// score; they replace whatever the index held for the set.
		var attempts []store.QuizAttempt
		for _, a := range f.Attempts {
			if store.CheckAttempt(f.Quiz, a) == nil {
				attempts = append(attempts, a)
			}
		}
		if l.Store.RestoreQuiz(ctx, f.Quiz, attempts) == nil {
			n++
		}
	}
	return n
}
