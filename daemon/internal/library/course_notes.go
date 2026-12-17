package library

import (
	"context"
	"crypto/sha256"
	"fmt"
	"math"
	"os"
	"strings"

	"github.com/walkerkiller/coursive/daemon/internal/canvas"
)

func linkedNoteLayer(d StudyDocument) (string, error) {
	for _, layer := range d.Layers {
		if layer.Visible && !layer.Locked {
			return layer.ID, nil
		}
	}
	return "", ErrStudyConflict
}

// LinkCourseNote binds only an indexed note owned by the canvas's course.
func (l *Library) LinkCourseNote(ctx context.Context, courseID, lectureID, noteID string) (string, error) {
	le, err := l.Store.Lecture(ctx, lectureID)
	if err != nil {
		return "", err
	}
	n, err := l.Store.Note(ctx, noteID)
	if err != nil {
		return "", err
	}
	if le.CourseID != courseID || n.CourseID != courseID {
		return "", ErrStudyInvalid
	}
	sum := sha256.Sum256([]byte(n.ID))
	cardID := fmt.Sprintf("note-%x", sum[:16])
	l.entities.Lock()
	defer l.entities.Unlock()
	root, dir, err := l.studyRoot(ctx, lectureID)
	if err != nil {
		return "", err
	}
	defer root.Close()
	d, err := canvas.ReadStudy(root, dir)
	if err != nil {
		return "", err
	}
	x, y := 940.0, 0.0
	for _, card := range d.Objects {
		if card.Type == "text" && card.Generation == "linked-note" && card.DocumentID == n.ID {
			return card.ID, nil
		}
		if card.ID == cardID {
			return "", ErrStudyConflict
		}
		if card.ID == "lecture" {
			y = card.Y
		}
		x = math.Max(x, card.X+math.Hypot(card.W, card.H)+48)
	}
	layer, err := linkedNoteLayer(d)
	if err != nil {
		return "", err
	}
	d.Objects = append(d.Objects, StudyObject{ID: cardID, Type: "text", Layer: layer,
		X: x, Y: y, W: 600, H: 620, Title: n.Title, DocumentID: n.ID, Generation: "linked-note"})
	_, err = l.saveStudy(ctx, root, dir, lectureID, d)
	return cardID, err
}

// EnsureCourseFolder creates a single named folder inside the course intake.
func (l *Library) EnsureCourseFolder(ctx context.Context, courseID, name string) (string, error) {
	if strings.TrimSpace(name) != name || name == "" || name == "." || name == ".." || len(name) > 140 ||
		strings.HasPrefix(name, ".") || strings.HasSuffix(name, ".") || Sanitize(name, "") != name ||
		strings.ContainsAny(name, "/\\:\x00") {
		return "", ErrStudyInvalid
	}
	l.commits.Lock()
	defer l.commits.Unlock()
	c, err := l.Store.Course(ctx, courseID)
	if err != nil {
		return "", err
	}
	if c.Dir == "" {
		return "", ErrStudyInvalid
	}
	destination := c.Dir + "/" + courseInbox + "/" + name
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return "", err
	}
	defer root.Close()
	if err := canvas.CheckedStudyDir(root, destination, true); err != nil {
		return "", err
	}
	return destination, nil
}
