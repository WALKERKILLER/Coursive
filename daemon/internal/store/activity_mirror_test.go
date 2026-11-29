package store

import (
	"context"
	"errors"
	"fmt"
	"path/filepath"
	"testing"
)

func TestActivityReportCountedOnce(t *testing.T) {
	ctx := context.Background()
	s, err := Open(filepath.Join(t.TempDir(), "db"))
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	mirrors := 0
	mirror := func([]ActivityRow) error { mirrors++; return nil }
	for _, token := range []string{"first", "retry"} {
		if err := s.AddActivityMirrored(ctx, token, "report-0001", "2026-10-13", "watch", "", "", 120, 0, mirror); err != nil {
			t.Fatal(err)
		}
	}
	if committed, err := s.MirrorCommitted(ctx, "retry"); err != nil || committed {
		t.Fatalf("a retry committed a token: %t, %v", committed, err)
	}
	if err := s.AddActivityMirrored(ctx, "", "report-0002", "2026-10-13", "watch", "", "", 30, 0, mirror); err != nil {
		t.Fatal(err)
	}
	rows, _ := s.ActivityRows(ctx)
	if len(rows) != 1 || rows[0].Seconds != 150 || mirrors != 2 {
		t.Fatalf("rows = %+v, mirrors = %d", rows, mirrors)
	}
}

func TestActivityBucketSaturatesWithinRestorableLimits(t *testing.T) {
	ctx := context.Background()
	s, err := Open(filepath.Join(t.TempDir(), "db"))
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	if err := s.AddActivity(ctx, "2026-10-13", "watch", "", "", MaxDaySeconds-100, 0); err != nil {
		t.Fatal(err)
	}
	if err := s.AddActivity(ctx, "2026-10-13", "ask", "", "", 0, MaxDayCount-10); err != nil {
		t.Fatal(err)
	}
	var mirrored []ActivityRow
	mirror := func(rows []ActivityRow) error { mirrored = rows; return nil }
	for i, r := range []struct {
		kind           string
		seconds, count int64
	}{{"watch", 300, 0}, {"watch", 300, 0}, {"ask", 0, 50}} {
		if err := s.AddActivityMirrored(ctx, "", fmt.Sprintf("report-%04d", i), "2026-10-13", r.kind, "", "", r.seconds, r.count, mirror); err != nil {
			t.Fatal(err)
		}
	}
	got := map[string]ActivityRow{}
	for _, r := range mirrored {
		if err := CheckActivityRow(r); err != nil {
			t.Errorf("mirrored row would be dropped on rebuild: %v", err)
		}
		got[r.Kind] = r
	}
	if got["watch"].Seconds != MaxDaySeconds || got["ask"].Count != MaxDayCount {
		t.Fatalf("rows = %+v", mirrored)
	}
}

func TestActivityDayBucketLimit(t *testing.T) {
	ctx := context.Background()
	s, err := Open(filepath.Join(t.TempDir(), "db"))
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	for i := range MaxDayBuckets {
		if err := s.AddActivity(ctx, "2026-10-13", "watch", "", fmt.Sprintf("L%d", i), 10, 0); err != nil {
			t.Fatal(err)
		}
	}
	if err := s.AddActivity(ctx, "2026-10-13", "watch", "", "one-more", 10, 0); !errors.Is(err, ErrDayFull) {
		t.Fatalf("new bucket on a full day: %v", err)
	}
	if err := s.AddActivity(ctx, "2026-10-13", "watch", "", "L0", 10, 0); err != nil {
		t.Fatalf("existing bucket on a full day: %v", err)
	}
	if err := s.AddActivity(ctx, "2026-10-14", "watch", "", "one-more", 10, 0); err != nil {
		t.Fatalf("next day: %v", err)
	}
}

func TestCheckActivityRow(t *testing.T) {
	ok := ActivityRow{Day: "2026-10-13", Kind: "watch", Seconds: 600}
	if err := CheckActivityRow(ok); err != nil {
		t.Fatal(err)
	}
	for _, r := range []ActivityRow{
		{Day: "2026-10-13", Kind: "sleep", Seconds: 60},
		{Day: "2026-02-30", Kind: "watch", Seconds: 60},
		{Day: "0001-01-01", Kind: "watch", Seconds: 60},
		{Day: "2999-01-01", Kind: "watch", Seconds: 60},
		{Day: "2026-10-13", Kind: "watch", Seconds: -5},
		{Day: "2026-10-13", Kind: "watch", Seconds: 90000},
		{Day: "2026-10-13", Kind: "ask", Seconds: 60, Count: 1},
		{Day: "2026-10-13", Kind: "read"},
	} {
		if CheckActivityRow(r) == nil {
			t.Errorf("accepted %+v", r)
		}
	}
}
