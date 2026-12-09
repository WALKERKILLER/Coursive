package datasync

import (
	"cmp"
	"encoding/json"
	"errors"
	"math"
	"slices"
)

type operation struct {
	Entry
	Clock map[string]uint64 `json:"clock"`
}

func compareOperation(a, b operation) int {
	if c := cmp.Compare(max(a.MTime, a.Deleted), max(b.MTime, b.Deleted)); c != 0 {
		return c
	}
	if (a.Deleted != 0) != (b.Deleted != 0) {
		if a.Deleted != 0 {
			return 1
		}
		return -1
	}
	return cmp.Compare(a.Hash, b.Hash)
}

func operations(e folderEntry) []operation {
	if len(e.Frontier) > 0 {
		return e.Frontier
	}
	if len(e.Clock) == 0 {
		return nil
	}
	return []operation{{e.Entry, e.Clock}}
}

func combine(a, b folderEntry) folderEntry {
	candidates := append(slices.Clone(operations(a)), operations(b)...)
	frontier := make([]operation, 0, len(candidates))
	for i, v := range candidates {
		covered := false
		for j, other := range candidates {
			if i == j || !dominates(other.Clock, v.Clock) {
				continue
			}
			if !dominates(v.Clock, other.Clock) || compareOperation(other, v) > 0 || compareOperation(other, v) == 0 && j < i {
				covered = true
				break
			}
		}
		if !covered {
			frontier = append(frontier, v)
		}
	}
	if len(frontier) == 0 {
		return folderEntry{}
	}
	slices.SortFunc(frontier, func(a, b operation) int {
		if c := compareOperation(b, a); c != 0 {
			return c
		}
		return cmp.Compare(clockKey(a.Clock), clockKey(b.Clock))
	})
	e := folderEntry{Entry: frontier[0].Entry}
	for _, v := range frontier {
		e.Clock = joinClock(e.Clock, v.Clock)
	}
	if len(frontier) > 1 {
		e.Frontier = frontier
	}
	return e
}

func clockKey(c map[string]uint64) string { b, _ := json.Marshal(c); return string(b) }

func validateClocks(e folderEntry) error {
	valid := func(c map[string]uint64) bool {
		if len(c) == 0 {
			return false
		}
		for id, n := range c {
			if id == "" || n == 0 || n == math.MaxUint64 {
				return false
			}
		}
		return true
	}
	if !valid(e.Clock) {
		return errors.New("设备清单缺少有效的版本向量")
	}
	for _, op := range e.Frontier {
		if !valid(op.Clock) {
			return errors.New("并发记录版本向量无效")
		}
	}
	return nil
}
