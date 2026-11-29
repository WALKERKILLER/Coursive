package library

import (
	"context"
	"database/sql"
	"errors"
	"os"
	"testing"

	"github.com/walkerkiller/coursive/daemon/internal/store"
)

func TestScheduleCommitFailureRestoresSnapshot(t *testing.T) {
	ctx := context.Background()
	l, st := openLib(t)
	item := store.ScheduleItem{ID: "exam", Source: "user", Kind: "exam", Title: "考试", DueDate: "2026-12-05"}
	if err := l.SaveScheduleItem(ctx, item, nil); err != nil {
		t.Fatal(err)
	}
	prior, err := st.ScheduleItem(ctx, item.ID)
	if err != nil {
		t.Fatal(err)
	}
	file := l.Abs("schedule.json")
	before, err := os.ReadFile(file)
	if err != nil {
		t.Fatal(err)
	}
	allowCommit := rejectMirrorCommit(t, st.DB, "DELETE ON schedule")
	requireMirrorCommitFailure(t, l.DeleteScheduleItem(ctx, item.ID))
	after, err := os.ReadFile(file)
	if err != nil || string(after) != string(before) || journals(t, l) != 0 {
		t.Fatalf("failed delete changed snapshot: %q, %v", after, err)
	}
	if kept, err := st.ScheduleItem(ctx, item.ID); err != nil || kept != prior {
		t.Fatalf("failed delete changed index: %+v, %v", kept, err)
	}
	allowCommit()
	if err := l.DeleteScheduleItem(ctx, item.ID); err != nil {
		t.Fatal(err)
	}
	if n, err := l.Reindex(ctx); err != nil || n != 0 {
		t.Fatalf("delete left an item in the snapshot: %d, %v", n, err)
	}
	if _, err := st.ScheduleItem(ctx, item.ID); !errors.Is(err, sql.ErrNoRows) {
		t.Fatalf("deleted item was restored: %v", err)
	}
}
