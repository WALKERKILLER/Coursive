package store

import (
	"context"
	"fmt"
	"path/filepath"
	"testing"
)

func BenchmarkUnifiedSearch(b *testing.B) {
	ctx := context.Background()
	s, err := Open(filepath.Join(b.TempDir(), "library.db"))
	if err != nil {
		b.Fatal(err)
	}
	defer s.Close()
	indexes := make([]CanvasIndex, 40)
	for i := range indexes {
		c := CanvasIndex{ID: fmt.Sprintf("nb:%032x", i), Kind: "notebook", Title: fmt.Sprintf("Canvas %d", i), Packs: []string{fmt.Sprintf("pack-%d", i%8)}}
		for j := 0; j < 40; j++ {
			c.Cards = append(c.Cards, CardIndex{ID: fmt.Sprintf("card-%d", j), Type: "text", Title: fmt.Sprintf("Section %d", j), Body: fmt.Sprintf("学习笔记 温故知新 第%d项", j), Summary: "局部检索摘要"})
		}
		indexes[i] = c
	}
	if err = s.ReplaceCanvasIndexes(ctx, indexes, true); err != nil {
		b.Fatal(err)
	}
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		hits, e := s.UnifiedSearch(ctx, "温故知新", indexes[0].ID, "", 40)
		if e != nil || len(hits) != 40 || hits[0].Tier != 1 {
			b.Fatal(e, len(hits))
		}
	}
}
