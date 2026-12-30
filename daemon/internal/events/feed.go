package events

import (
	"encoding/json"
	"os"
	"sort"
	"sync"
	"time"
)

const keepNotifications = 200

type Notification struct {
	ID        string `json:"id"`   // stable key, e.g. "lecture_ready:<lecture id>"
	Kind      string `json:"kind"` // lecture_added | lecture_ready | assignment_new | assignment_due | announcement
	Title     string `json:"title"`
	Body      string `json:"body,omitempty"`
	CourseID  string `json:"course_id,omitempty"`
	LectureID string `json:"lecture_id,omitempty"`
	URL       string `json:"url,omitempty"` // web page to open, e.g. on a learning platform
	At        int64  `json:"at"`
	Read      bool   `json:"read"`
}

// Feed persists notifications by ID and publishes new arrivals (spec 0010).
type Feed struct {
	path    string
	publish func(Notification)

	mu    sync.Mutex
	items []Notification
}

// OpenFeed loads the feed from path ("" keeps it in memory).
func OpenFeed(path string, publish func(Notification)) *Feed {
	f := &Feed{path: path, publish: publish}
	if b, err := os.ReadFile(path); err == nil {
		json.Unmarshal(b, &f.items)
	}
	return f
}

// Add records a new item and announces it; an ID seen before is ignored.
func (f *Feed) Add(it Notification) bool {
	if it.At == 0 {
		it.At = time.Now().Unix()
	}
	f.mu.Lock()
	for _, x := range f.items {
		if x.ID == it.ID {
			f.mu.Unlock()
			return false
		}
	}
	f.items = append(f.items, it)
	sort.SliceStable(f.items, func(i, j int) bool { return f.items[i].At > f.items[j].At })
	if len(f.items) > keepNotifications {
		f.items = f.items[:keepNotifications]
	}
	f.saveLocked()
	f.mu.Unlock()
	if f.publish != nil {
		f.publish(it)
	}
	return true
}

// List returns the items, newest first, and the unread count.
func (f *Feed) List() ([]Notification, int) {
	f.mu.Lock()
	defer f.mu.Unlock()
	out := append([]Notification{}, f.items...)
	unread := 0
	for _, x := range out {
		if !x.Read {
			unread++
		}
	}
	return out, unread
}

// MarkRead marks the given items, or all with ids == nil.
func (f *Feed) MarkRead(ids []string) {
	want := map[string]bool{}
	for _, id := range ids {
		want[id] = true
	}
	f.mu.Lock()
	for i := range f.items {
		if ids == nil || want[f.items[i].ID] {
			f.items[i].Read = true
		}
	}
	f.saveLocked()
	f.mu.Unlock()
}

func (f *Feed) saveLocked() {
	if f.path == "" {
		return
	}
	b, _ := json.Marshal(f.items)
	tmp := f.path + ".tmp"
	if os.WriteFile(tmp, b, 0o600) == nil {
		os.Rename(tmp, f.path)
	}
}
