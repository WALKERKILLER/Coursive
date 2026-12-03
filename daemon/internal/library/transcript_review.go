package library

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path"
	"strings"

	"github.com/walkerkiller/coursive/daemon/internal/store"
)

type TranscriptSuggestion struct {
	ID        string `json:"id"`
	Segment   int    `json:"segment"`
	Original  string `json:"original"`
	Guess     string `json:"guess"`
	Reason    string `json:"reason"`
	Evidence  string `json:"evidence"`
	Dismissed bool   `json:"dismissed"`
}

type TranscriptReview struct {
	RunID       string                 `json:"run_id"`
	Fingerprint string                 `json:"fingerprint"`
	State       string                 `json:"state"`
	Model       string                 `json:"model"`
	Completed   int                    `json:"completed"`
	Rejected    int                    `json:"rejected"`
	Total       int                    `json:"total"`
	Updated     int64                  `json:"updated"`
	Error       string                 `json:"error,omitempty"`
	Stale       bool                   `json:"stale"`
	Suggestions []TranscriptSuggestion `json:"suggestions"`
}

func TranscriptFingerprint(segs []store.Segment) string {
	b, _ := json.Marshal(segs)
	h := sha256.Sum256(b)
	return hex.EncodeToString(h[:])
}

// TranscriptReview reads historical annotations without creating a lecture
// directory or changing its original transcript.
func (l *Library) TranscriptReview(ctx context.Context, id string) (TranscriptReview, error) {
	var r TranscriptReview
	lec, err := l.Store.Lecture(ctx, id)
	if err != nil {
		return r, err
	}
	if lec.Dir == "" || path.Clean(lec.Dir) != lec.Dir || !strings.HasPrefix(lec.Dir, "courses/") {
		return r, fmt.Errorf("课次尚无本机目录")
	}
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return r, err
	}
	defer root.Close()
	if err := checkedStudyDir(root, lec.Dir, false); err != nil {
		return r, err
	}
	segs, err := l.Store.Segments(ctx, id, 0, 0)
	if err != nil {
		return r, err
	}
	b, err := readCanvasBytes(root, path.Join(lec.Dir, "transcript-review.json"), 1<<20)
	switch {
	case errors.Is(err, os.ErrNotExist):
		r = TranscriptReview{State: "none", Suggestions: []TranscriptSuggestion{}}
	case errors.Is(err, ErrStudyLimit):
		return r, fmt.Errorf("审校文件超过限制")
	case err != nil:
		return r, err
	default:
		if err := json.Unmarshal(b, &r); err != nil {
			return r, err
		}
	}
	current := TranscriptFingerprint(segs)
	if r.State == "none" && r.Fingerprint == "" {
		r.Fingerprint = current
	}
	if r.State == "running" {
		r.State = "interrupted"
	}
	r.Stale = r.Fingerprint != current
	return r, nil
}
