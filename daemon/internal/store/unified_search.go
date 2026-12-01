package store

import (
	"context"
	"database/sql"
	"strings"
)

type UnifiedHit struct {
	Kind      string `json:"kind"`
	Tier      int    `json:"tier"`
	CanvasID  string `json:"canvas_id,omitempty"`
	CardID    string `json:"card_id,omitempty"`
	PackID    string `json:"pack_id,omitempty"`
	LectureID string `json:"lecture_id,omitempty"`
	NoteID    string `json:"note_id,omitempty"`
	Path      string `json:"path,omitempty"`
	Title     string `json:"title"`
	Snippet   string `json:"snippet"`
	StartMs   int64  `json:"start_ms,omitempty"`
	Offset    int    `json:"offset,omitempty"`
}

func (s *Store) UnifiedSearch(ctx context.Context, q, canvas, pack string, limit int) ([]UnifiedHit, error) {
	match := "\"" + strings.ReplaceAll(q, "\"", "\"\"") + "\""
	cardWhere := "a.rowid IN (SELECT rowid FROM canvas_cards_fts WHERE canvas_cards_fts MATCH :match)"
	segWhere := "g.rowid IN (SELECT rowid FROM segments_fts WHERE segments_fts MATCH :match)"
	noteWhere := "n.rowid IN (SELECT rowid FROM notes_fts WHERE notes_fts MATCH :match)"
	if len([]rune(q)) < 3 {
		cardWhere = "instr(lower(a.title||' '||a.body||' '||a.memory_summary||' '||a.concepts_text),lower(:query))>0"
		segWhere = "instr(lower(g.text),lower(:query))>0"
		noteWhere = "instr(lower(n.title||' '||n.body),lower(:query))>0"
	}
	query := `WITH near(pack_id) AS (SELECT pack_id FROM canvas_packs WHERE canvas_id=:canvas UNION SELECT :pack WHERE :pack!=''),
 hits(kind,tier,canvas_id,card_id,pack_id,lecture_id,note_id,path,title,snippet,start_ms) AS (
 SELECT 'card',CASE WHEN a.canvas_id=:canvas THEN 1 WHEN EXISTS(SELECT 1 FROM canvas_packs p JOIN near USING(pack_id) WHERE p.canvas_id=a.canvas_id) THEN 2 ELSE 4 END,
 a.canvas_id,a.card_id,COALESCE((SELECT p.pack_id FROM canvas_packs p WHERE p.canvas_id=a.canvas_id ORDER BY p.pack_id LIMIT 1),''),c.lecture_id,'','',a.title,
 CASE WHEN a.memory_summary!='' THEN a.memory_summary ELSE a.body END,0
 FROM canvas_cards a JOIN canvases c ON c.id=a.canvas_id WHERE ` + cardWhere + `
 UNION ALL SELECT 'transcript',CASE WHEN l.course_id IN near THEN 3 ELSE 4 END,'','',l.course_id,l.id,'','',l.title,g.text,g.start_ms
 FROM segments g JOIN lectures l ON l.id=g.lecture_id WHERE ` + segWhere + `
 UNION ALL SELECT 'note',CASE WHEN n.course_id IN near THEN 3 ELSE 4 END,'','',n.course_id,n.lecture_id,n.id,'',n.title,n.body,0
 FROM notes n WHERE ` + noteWhere + `
 UNION ALL SELECT 'courseware',CASE WHEN l.course_id IN near THEN 3 ELSE 4 END,'','',l.course_id,l.id,'',a.path,COALESCE(json_extract(a.meta_json,'$.name'),a.path),'',0
 FROM assets a JOIN lectures l ON l.id=a.lecture_id WHERE a.kind IN ('courseware','material') AND instr(lower(a.path||' '||COALESCE(json_extract(a.meta_json,'$.name'),'')),lower(:query))>0
 )
 SELECT kind,tier,canvas_id,card_id,pack_id,lecture_id,note_id,path,title,substr(snippet, max(1,instr(lower(snippet),lower(:query))-32),180),start_ms
 FROM hits ORDER BY tier,CASE WHEN instr(lower(title),lower(:query))>0 THEN 0 ELSE 1 END,kind,title,canvas_id,card_id,start_ms LIMIT :limit`
	// Named parameters are reused across the four branches.
	args := []any{sql.Named("canvas", canvas), sql.Named("pack", pack), sql.Named("query", q), sql.Named("limit", limit)}
	if len([]rune(q)) >= 3 {
		args = append(args, sql.Named("match", match))
	}
	rows, err := s.DB.QueryContext(ctx, query, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	hits := []UnifiedHit{}
	for rows.Next() {
		var h UnifiedHit
		if err = rows.Scan(&h.Kind, &h.Tier, &h.CanvasID, &h.CardID, &h.PackID, &h.LectureID, &h.NoteID, &h.Path, &h.Title, &h.Snippet, &h.StartMs); err != nil {
			return nil, err
		}
		hits = append(hits, h)
	}
	return hits, rows.Err()
}
