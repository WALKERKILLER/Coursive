package library

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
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

func (l *Library) reviewRoot(ctx context.Context, id string) (*os.Root, string, []store.Segment, error) {
	lec, err := l.Store.Lecture(ctx, id)
	if err != nil {
		return nil, "", nil, err
	}
	if lec.Dir == "" || path.Clean(lec.Dir) != lec.Dir || !strings.HasPrefix(lec.Dir, "courses/") {
		return nil, "", nil, fmt.Errorf("课次尚无本机目录")
	}
	segs, err := l.Store.Segments(ctx, id, 0, 0)
	if err != nil {
		return nil, "", nil, err
	}
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return nil, "", nil, err
	}
	if err := checkedStudyDir(root, lec.Dir, false); err != nil {
		root.Close()
		return nil, "", nil, err
	}
	return root, path.Join(lec.Dir, "transcript-review.json"), segs, nil
}

func readReview(root *os.Root, rel string) (TranscriptReview, error) {
	empty := TranscriptReview{State: "none", Suggestions: []TranscriptSuggestion{}}
	stat, e := root.Lstat(rel)
	if os.IsNotExist(e) {
		return empty, nil
	}
	if e != nil {
		return empty, e
	}
	if !stat.Mode().IsRegular() {
		return empty, ErrStudyInvalid
	}
	f, e := root.Open(rel)
	if e != nil {
		return empty, e
	}
	defer f.Close()
	b, e := io.ReadAll(io.LimitReader(f, 1<<20+1))
	if e != nil {
		return empty, e
	}
	if len(b) > 1<<20 {
		return empty, fmt.Errorf("审校文件超过限制")
	}
	var r TranscriptReview
	e = json.Unmarshal(b, &r)
	return r, e
}

func (l *Library) TranscriptReview(ctx context.Context, id string) (TranscriptReview, error) {
	root, rel, segs, e := l.reviewRoot(ctx, id)
	if e != nil {
		return TranscriptReview{}, e
	}
	defer root.Close()
	r, e := readReview(root, rel)
	if e != nil {
		return r, e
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
