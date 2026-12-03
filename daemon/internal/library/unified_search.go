package library

import (
	"context"
	"sort"
	"strings"

	"github.com/walkerkiller/coursive/daemon/internal/store"
)

// UnifiedSearch searches canvas cards, transcripts, notes, course material
// names and the text of parsed courseware. Cards on the canvas come first,
// then hits in its course, or pack.
func (l *Library) UnifiedSearch(ctx context.Context, q, canvas, pack string, limit int) ([]store.UnifiedHit, error) {
	q = strings.TrimSpace(q)
	if len(q) > 1024 || limit < 0 || limit > 200 {
		return nil, ErrStudyLimit
	}
	if q == "" {
		return []store.UnifiedHit{}, nil
	}
	if limit == 0 {
		limit = 40
	}
	if canvas != "" && pack == "" {
		s, err := l.CanvasSummaryOf(ctx, canvas)
		if err != nil {
			return nil, err
		}
		if len(s.PackIDs) > 0 {
			pack = s.PackIDs[0]
		}
	}
	hits, err := l.Store.UnifiedSearch(ctx, q, pack, limit)
	if err != nil {
		return nil, err
	}
	rows, err := l.Store.DB.QueryContext(ctx, `SELECT DISTINCT l.id,l.course_id FROM assets a JOIN lectures l ON l.id=a.lecture_id
 WHERE a.kind='courseware' AND json_extract(a.meta_json,'$.parse.state')='done' ORDER BY l.course_id=? DESC,l.begin_at DESC`, pack)
	if err != nil {
		return nil, err
	}
	var ids []string
	course := map[string]string{}
	for rows.Next() {
		var id, c string
		if err = rows.Scan(&id, &c); err != nil {
			rows.Close()
			return nil, err
		}
		ids, course[id] = append(ids, id), c
	}
	rows.Close()
	if err = rows.Err(); err != nil {
		return nil, err
	}
	text, err := l.SearchCourseware(ctx, ids, q, limit)
	if err != nil {
		return nil, err
	}
	// A passage replaces the bare name hit for the same file.
	found := map[string]bool{}
	for _, h := range text {
		found[h.File] = true
	}
	out := hits[:0]
	for _, h := range hits {
		if h.Kind != "courseware" || !found[h.Path] {
			out = append(out, h)
		}
	}
	for _, h := range text {
		tier := 4
		if course[h.LectureID] == pack {
			tier = 3
		}
		snippet := []rune(h.Snippet)
		out = append(out, store.UnifiedHit{Kind: "courseware", Tier: tier, PackID: course[h.LectureID], LectureID: h.LectureID, Path: h.File, Title: h.Name, Snippet: string(snippet[:min(len(snippet), 180)]), Offset: h.Offset})
	}
	cards, err := l.searchCanvasCards(ctx, q, canvas, pack)
	if err != nil {
		return nil, err
	}
	out = append(cards, out...)
	sort.SliceStable(out, func(i, j int) bool { return out[i].Tier < out[j].Tier })
	return out[:min(limit, len(out))], nil
}
