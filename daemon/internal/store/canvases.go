package store

import (
	"context"
	"database/sql"
	"encoding/json"
)

type CanvasIndex struct {
	ID, Kind, Title, LectureID, Dir string
	Packs                           []string
	Pinned                          bool
	PendingDrafts                   int
	UpdatedAt, LastOpenedAt         int64
	Cards                           []CardIndex
}
type CardIndex struct {
	ID, Type, Title, Body, Summary, Concepts, Mastery, OriginCanvas, OriginCard string
	UpdatedAt                                                                   int64
}

// ReplaceCanvasIndexes publishes a complete set in one transaction during reindex.
// An ordinary save updates only the current canvas and changed card text.
func (s *Store) ReplaceCanvasIndexes(ctx context.Context, indexes []CanvasIndex, rebuild bool) error {
	tx, err := s.DB.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if rebuild {
		if _, err = tx.ExecContext(ctx, "DELETE FROM canvases"); err != nil {
			return err
		}
	}
	for _, c := range indexes {
		if err = writeCanvasIndex(ctx, tx, c); err != nil {
			return err
		}
	}
	return tx.Commit()
}

func writeCanvasIndex(ctx context.Context, tx *sql.Tx, c CanvasIndex) error {
	packs, _ := json.Marshal(c.Packs)
	_, err := tx.ExecContext(ctx, `INSERT INTO canvases(id,kind,title,pack_ids_json,lecture_id,pinned,card_count,pending_drafts,dir,updated_at,last_opened_at) VALUES(?,?,?,?,?,?,?,?,?,?,?)
 ON CONFLICT(id) DO UPDATE SET title=excluded.title,pack_ids_json=excluded.pack_ids_json,pinned=excluded.pinned,card_count=excluded.card_count,pending_drafts=excluded.pending_drafts,dir=excluded.dir,updated_at=excluded.updated_at,last_opened_at=excluded.last_opened_at`, c.ID, c.Kind, c.Title, string(packs), c.LectureID, c.Pinned, len(c.Cards), c.PendingDrafts, c.Dir, c.UpdatedAt, c.LastOpenedAt)
	if err != nil {
		return err
	}
	if _, err = tx.ExecContext(ctx, "DELETE FROM canvas_packs WHERE canvas_id=?", c.ID); err != nil {
		return err
	}
	for _, p := range c.Packs {
		if _, err = tx.ExecContext(ctx, "INSERT INTO canvas_packs VALUES(?,?)", c.ID, p); err != nil {
			return err
		}
	}
	ids := make([]string, 0, len(c.Cards))
	for _, card := range c.Cards {
		ids = append(ids, card.ID)
		_, err = tx.ExecContext(ctx, `INSERT INTO canvas_cards(canvas_id,card_id,card_type,title,body,memory_summary,concepts_text,mastery,origin_canvas,origin_card,updated_at) VALUES(?,?,?,?,?,?,?,?,?,?,?)
  ON CONFLICT(canvas_id,card_id) DO UPDATE SET card_type=excluded.card_type,title=excluded.title,body=excluded.body,memory_summary=excluded.memory_summary,concepts_text=excluded.concepts_text,mastery=excluded.mastery,origin_canvas=excluded.origin_canvas,origin_card=excluded.origin_card,updated_at=excluded.updated_at
  WHERE (card_type,title,body,memory_summary,concepts_text,mastery,origin_canvas,origin_card) IS NOT (excluded.card_type,excluded.title,excluded.body,excluded.memory_summary,excluded.concepts_text,excluded.mastery,excluded.origin_canvas,excluded.origin_card)`, c.ID, card.ID, card.Type, card.Title, card.Body, card.Summary, card.Concepts, card.Mastery, card.OriginCanvas, card.OriginCard, card.UpdatedAt)
		if err != nil {
			return err
		}
	}
	raw, _ := json.Marshal(ids)
	_, err = tx.ExecContext(ctx, "DELETE FROM canvas_cards WHERE canvas_id=? AND card_id NOT IN (SELECT value FROM json_each(?))", c.ID, string(raw))
	return err
}
