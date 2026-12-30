package events

import (
	"path/filepath"
	"testing"
)

func TestFeedDedupesPersistsAndMarksRead(t *testing.T) {
	path := filepath.Join(t.TempDir(), "n.json")
	var got []Notification
	f := OpenFeed(path, func(it Notification) { got = append(got, it) })
	if !f.Add(Notification{ID: "a", Kind: "lecture_ready", Title: "A", At: 10}) ||
		!f.Add(Notification{ID: "b", Title: "B", At: 20}) {
		t.Fatal("new items rejected")
	}
	if f.Add(Notification{ID: "a", Title: "again"}) {
		t.Fatal("duplicate accepted")
	}
	if len(got) != 2 {
		t.Fatalf("published %d", len(got))
	}
	items, unread := OpenFeed(path, nil).List()
	if len(items) != 2 || unread != 2 || items[0].ID != "b" {
		t.Fatalf("reload: %+v %d", items, unread)
	}
	f.MarkRead([]string{"a"})
	if _, unread := f.List(); unread != 1 {
		t.Fatalf("unread %d", unread)
	}
	f.MarkRead(nil)
	if _, unread := OpenFeed(path, nil).List(); unread != 0 {
		t.Fatalf("unread after all %d", unread)
	}
	for i := 0; i < keepNotifications+5; i++ {
		f.Add(Notification{ID: string(rune('A'+i%26)) + string(rune(i)), At: int64(100 + i)})
	}
	if items, _ := f.List(); len(items) != keepNotifications {
		t.Fatalf("kept %d", len(items))
	}
}
