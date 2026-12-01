package library

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"github.com/walkerkiller/coursive/daemon/internal/store"
	"io"
	"log"
	"os"
	"path"
	"slices"
	"sort"
	"strings"
)

func (l *Library) canvasIndex(ctx context.Context, h CanvasHandle, d StudyDocument, m StudyMemory) (store.CanvasIndex, error) {
	c := store.CanvasIndex{ID: h.CanonicalID, Kind: h.Kind, Title: h.meta.Title, LectureID: h.LectureID, Dir: h.Dir, Packs: h.meta.PackIDs, Pinned: h.meta.Pinned, UpdatedAt: h.meta.UpdatedAt, LastOpenedAt: h.meta.LastOpenedAt}
	if st, err := h.Root.Stat(h.Dir + "/study-canvas.json"); err == nil {
		c.UpdatedAt = max(c.UpdatedAt, st.ModTime().Unix())
	}
	add := func(id, kind, title, body string, origin *StudyOrigin) {
		mem := m.Cards[id]
		topics := append([]string{}, mem.Concepts...)
		topics = append(topics, mem.OpenQuestions...)
		topics = append(topics, mem.InkIntents...)
		row := store.CardIndex{ID: id, Type: kind, Title: title, Body: body, Summary: mem.Summary, Concepts: strings.Join(topics, "\n"), Mastery: mem.Mastery, UpdatedAt: max(c.UpdatedAt, mem.UpdatedAt)}
		if row.Mastery == "" {
			row.Mastery = "unknown"
		}
		if origin != nil {
			row.OriginCanvas = origin.CanvasID
			row.OriginCard = origin.CardID
		}
		c.Cards = append(c.Cards, row)
	}
	for _, o := range d.Objects {
		title, body := o.Title, studyText(o)
		if o.externalNote() {
			n, err := l.cardNote(ctx, h, o)
			if err != nil && !errors.Is(err, sql.ErrNoRows) {
				return c, err
			}
			body = n.Body
		}
		if o.Widget != nil {
			if title == "" {
				title = o.Widget.Fallback.Title
			}
			body += "\n" + o.Widget.Fallback.Summary
		}
		add(o.ID, o.Type, title, body, o.Origin)
	}
	for _, o := range d.PluginObjects {
		add(o.ID, o.Type, o.Content.Title, o.Content.Text, nil)
	}
	return c, nil
}

func (l *Library) indexCanvas(ctx context.Context, h CanvasHandle, d StudyDocument, m StudyMemory) error {
	index, err := l.canvasIndex(ctx, h, d, m)
	if err != nil {
		return err
	}
	err = l.Store.ReplaceCanvasIndexes(ctx, []store.CanvasIndex{index}, false)
	if err != nil {
		l.canvasIndexDirty = true
	}
	return err
}

// A failed cache update must not turn a successfully persisted stroke into a failed write.
// Queries retry the complete index before serving results.
func (l *Library) refreshCanvasIndex(ctx context.Context, h CanvasHandle, d *StudyDocument) {
	var err error
	if d == nil {
		var doc StudyDocument
		doc, err = readStudy(h.Root, h.Dir+"/study-canvas.json")
		d = &doc
	}
	if err == nil {
		var memory StudyMemory
		memory, err = readMemory(h)
		if err == nil {
			err = l.indexCanvas(ctx, h, *d, memory)
		}
	}
	if err != nil {
		l.canvasIndexDirty = true
		log.Printf("canvas index refresh: %v", err)
	}
}

// Called with studyMu held so a concurrent save cannot be overwritten by an older scan.
func (l *Library) rebuildCanvasIndex(ctx context.Context) (int, error) {
	l.canvasIndexDirty = true
	list, err := l.listCanvases(ctx, "", "", 0)
	if err != nil {
		return 0, err
	}
	indexes := make([]store.CanvasIndex, 0, len(list))
	for _, s := range list {
		h, err := l.resolveCanvas(ctx, s.ID)
		if err != nil {
			return 0, err
		}
		d, err := readStudy(h.Root, h.Dir+"/study-canvas.json")
		if err == nil {
			var m StudyMemory
			m, err = readMemory(h)
			if err == nil {
				var index store.CanvasIndex
				index, err = l.canvasIndex(ctx, h, d, m)
				if err == nil {
					indexes = append(indexes, index)
				}
			}
		}
		h.Root.Close()
		if err != nil {
			return 0, err
		}
	}
	if err = l.Store.ReplaceCanvasIndexes(ctx, indexes, true); err != nil {
		return 0, err
	}
	l.canvasIndexDirty = false
	return len(indexes), nil
}

func (l *Library) UnifiedSearch(ctx context.Context, q, canvas, pack string, limit int) ([]store.UnifiedHit, error) {
	q = strings.TrimSpace(q)
	if q == "" {
		return []store.UnifiedHit{}, nil
	}
	if len(q) > 1024 || limit < 0 || limit > 200 {
		return nil, ErrStudyLimit
	}
	if limit == 0 {
		limit = 40
	}
	l.studyMu.Lock()
	if l.canvasIndexDirty {
		if _, err := l.rebuildCanvasIndex(ctx); err != nil {
			l.studyMu.Unlock()
			return nil, err
		}
	}
	var packs []string
	if canvas != "" {
		h, err := l.resolveCanvas(ctx, canvas)
		if err != nil {
			l.studyMu.Unlock()
			return nil, err
		}
		canvas = h.CanonicalID
		packs = h.PackIDs
		h.Root.Close()
	}
	l.studyMu.Unlock()
	if pack != "" {
		packs = append(packs, pack)
	}
	hits, err := l.Store.UnifiedSearch(ctx, q, canvas, pack, limit)
	if err != nil {
		return nil, err
	}
	// Parsed courseware is file-backed. Keep its paths confined to the originating
	// asset's managed parse folder, even when a copied SQLite index is stale.
	rows, err := l.Store.DB.QueryContext(ctx, `SELECT a.lecture_id,l.course_id,l.dir,a.path,a.meta_json FROM assets a JOIN lectures l ON l.id=a.lecture_id WHERE a.kind='courseware' AND json_extract(a.meta_json,'$.parse.state')='done'`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return nil, err
	}
	defer root.Close()
	seen := map[string]bool{}
	for _, h := range hits {
		if h.Path != "" {
			seen[h.Path] = true
		}
	}
	for rows.Next() {
		var lecture, course, dir, rel, raw string
		if err = rows.Scan(&lecture, &course, &dir, &rel, &raw); err != nil {
			return nil, err
		}
		var meta CoursewareMeta
		if seen[rel] || json.Unmarshal([]byte(raw), &meta) != nil || meta.Parse == nil || dir == "" || !strings.HasPrefix(rel, dir+"/") || path.Clean(rel) != rel || meta.Parse.MD != ParsedDir(rel)+"/full.md" {
			continue
		}
		if checkedStudyDir(root, path.Dir(meta.Parse.MD), false) != nil {
			continue
		}
		info, err := root.Lstat(meta.Parse.MD)
		if err != nil || !info.Mode().IsRegular() {
			continue
		}
		body, err := l.parsedSearchText(root, meta.Parse.MD, info)
		if err != nil {
			continue
		}
		pos := strings.Index(strings.ToLower(body), strings.ToLower(q))
		if pos < 0 {
			continue
		}
		// Compute display offsets from runes rather than indexing UTF-8 at byte boundaries.
		at := len([]rune(strings.ToLower(body)[:pos]))
		runes := []rune(body)
		if at > len(runes) {
			continue
		}
		tier := 4
		if slices.Contains(packs, course) {
			tier = 3
		}
		hits = append(hits, store.UnifiedHit{Kind: "courseware", Tier: tier, PackID: course, LectureID: lecture, Path: rel, Title: meta.Name, Snippet: string(runes[max(0, at-32):min(len(runes), at+148)]), Offset: at})
	}
	if err = rows.Err(); err != nil {
		return nil, err
	}
	sort.SliceStable(hits, func(i, j int) bool { return hits[i].Tier < hits[j].Tier })
	return hits[:min(limit, len(hits))], nil
}

type parsedSearchFile struct {
	modified int64
	size     int64
	body     string
}

func (l *Library) parsedSearchText(root *os.Root, rel string, info os.FileInfo) (string, error) {
	l.parsedMu.Lock()
	defer l.parsedMu.Unlock()
	if cached, ok := l.parsedFiles[rel]; ok && cached.modified == info.ModTime().UnixNano() && cached.size == info.Size() {
		return cached.body, nil
	}
	if info.Size() > 16<<20 {
		return "", ErrStudyLimit
	}
	f, err := root.Open(rel)
	if err != nil {
		return "", err
	}
	defer f.Close()
	data, err := io.ReadAll(io.LimitReader(f, (16<<20)+1))
	if err != nil {
		return "", err
	}
	if len(data) > 16<<20 {
		return "", ErrStudyLimit
	}
	if l.parsedFiles == nil || l.parsedBytes+len(data) > 64<<20 {
		l.parsedFiles = map[string]parsedSearchFile{}
		l.parsedBytes = 0
	}
	l.parsedBytes -= len(l.parsedFiles[rel].body)
	body := string(data)
	l.parsedFiles[rel] = parsedSearchFile{info.ModTime().UnixNano(), info.Size(), body}
	l.parsedBytes += len(data)
	return body, nil
}
