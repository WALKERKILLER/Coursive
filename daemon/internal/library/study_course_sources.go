package library

import (
	"context"
	"errors"
	"os"
	"strings"
	"unicode/utf8"

	"github.com/walkerkiller/coursive/daemon/internal/canvas"
)

func (l *Library) studyCourseCatalog(ctx context.Context, lecture string) ([]CatalogItem, error) {
	lec, e := l.Store.Lecture(ctx, lecture)
	if e != nil {
		return nil, e
	}
	return l.CourseCatalog(ctx, lec.CourseID)
}

func (l *Library) ReadStudyCourseSource(ctx context.Context, lecture string, q StudySourceRead) (StudyCourseSource, error) {
	var out StudyCourseSource
	if q.Offset < 0 || q.Limit < 0 {
		return out, ErrStudyInvalid
	}
	items, err := l.studyCourseCatalog(ctx, lecture)
	if err != nil {
		return out, err
	}
	item, ok := lookupCourseFile(items, l.currentCoursewarePath(ctx, q.Source.Path))
	if !ok {
		return out, ErrStudyInvalid
	}
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return out, err
	}
	defer root.Close()
	source, _, err := l.readCatalogStudySource(ctx, root, item, items, q)
	return source, err
}

// The caller resolves and checks the catalog scope. The original hash is also
// the file version returned by the course material inspector.
func (l *Library) readCatalogStudySource(ctx context.Context, root *os.Root, item CatalogItem, items []CatalogItem, q StudySourceRead) (StudyCourseSource, string, error) {
	if q.Limit == 0 || q.Limit > 12000 {
		q.Limit = 12000
	}
	out := canvas.CatalogStudySource(item)
	var text, pageBytes []byte
	var blocks canvas.PageIndex
	var originalHash string
	switch item.FileType {
	case "txt", "md", "srt", "vtt", "csv", "c", "h", "py":
		out.Representation = "file_text"
		var err error
		text, err = canvas.ReadBoundedStudyFile(ctx, root, item.Path)
		if err != nil {
			return out, "", err
		}
	default:
		out.Representation = "parsed_markdown"
		found := false
		assets, err := l.Courseware(ctx, item.LectureID)
		if err != nil {
			return out, "", err
		}
		for _, a := range assets {
			if a.Path != item.Path {
				continue
			}
			m := CoursewareInfo(a)
			f, inputHash, err := m.OpenParsedMarkdown(ctx, root, a.Path)
			if errors.Is(err, ErrCoursewareUnparsed) || errors.Is(err, ErrCoursewareUnverified) {
				break
			}
			if err != nil {
				return out, "", err
			}
			text, err = canvas.ReadMaterialBytes(ctx, f, canvas.StudySourceByteLimit)
			f.Close()
			if err != nil {
				return out, "", err
			}
			blocks, pageBytes = m.readPageIndex(ctx, root, a.Path, canvas.StudySourceByteLimit)
			originalHash = inputHash
			found = true
			break
		}
		if !found {
			return out, "", nil
		}
	}
	if !utf8.Valid(text) {
		return out, "", ErrStudyInvalid
	}
	textHash := materialHash(text)
	if out.Representation == "file_text" {
		originalHash = textHash
	}
	out.Fingerprint = canvas.StudyHash(originalHash + "/" + textHash + "/" + materialHash(pageBytes))
	if q.Source.Fingerprint != "" && q.Source.Fingerprint != out.Fingerprint {
		return out, "", ErrStudyConflict
	}
	out.Availability = "readable"
	chunk, end, size, err := canvas.UTF16Range(string(text), q.Offset, q.Limit)
	if err != nil {
		return out, "", err
	}
	out.Offset, out.End, out.Text = q.Offset, end, chunk
	// Only a complete, unambiguous parse block may supply an exact page. Partial
	// prefixes and image filenames are never page evidence.
	exact := strings.TrimSpace(out.Text)
	matchedPage := 0
	ambiguous := false
	if len([]rune(exact)) >= 12 {
		for _, block := range blocks {
			if strings.TrimSpace(block.Text) == exact {
				if matchedPage != 0 && matchedPage != block.Page+1 {
					ambiguous = true
				}
				matchedPage = block.Page + 1
			}
		}
	}
	if !ambiguous {
		out.Page = matchedPage
	}
	if end < size {
		out.NextOffset = end
	}
	// Bound every verified sentence in the excerpt, not only the search hit.
	// Repeated text cannot establish a unique transcript time.
	if item.Category == "transcript" {
		segs, e := l.Store.Segments(ctx, item.LectureID, 0, 0)
		if e != nil {
			return out, "", e
		}
		matched := false
		for _, seg := range segs {
			if seg.Text == "" || !strings.Contains(out.Text, seg.Text) || strings.Count(string(text), seg.Text) != 1 {
				continue
			}
			at := strings.Index(string(text), seg.Text)
			start := canvas.TextUnits(string(text[:at]))
			stop := start + canvas.TextUnits(seg.Text)
			if start < q.Offset || stop > end {
				continue
			}
			if !matched || seg.StartMs < out.TimeStartMs {
				out.TimeStartMs = seg.StartMs
			}
			out.TimeEndMs = max(out.TimeEndMs, seg.EndMs)
			matched = true
		}
		if matched {
			for _, candidate := range items {
				if candidate.LectureID == item.LectureID && candidate.Category == "video" {
					out.VideoPath = candidate.Path
					break
				}
			}
		}
	}
	if q.Source.Fingerprint != "" && q.Source.VideoPath != out.VideoPath {
		return out, "", ErrStudyConflict
	}
	return out, originalHash, nil
}
func (l *Library) ResolveStudyCourseSource(ctx context.Context, lecture string, q StudySourceRead) (StudyCourseSource, error) {
	if q.Source.Fingerprint == "" || q.Source.End <= q.Source.Offset {
		return StudyCourseSource{}, ErrStudyInvalid
	}
	q.Offset = q.Source.Offset
	q.Limit = q.Source.End - q.Source.Offset
	if q.Limit > 12000 {
		return StudyCourseSource{}, ErrStudyInvalid
	}
	out, e := l.ReadStudyCourseSource(ctx, lecture, q)
	if e == nil && (out.Availability != "readable" || out.End != q.Source.End) {
		return out, ErrStudyConflict
	}
	return out, e
}
func (l *Library) SearchStudyCourseSources(ctx context.Context, lecture, query string) ([]StudyCourseSource, error) {
	if len([]rune(query)) > 500 {
		return nil, ErrStudyInvalid
	}
	lec, e := l.Store.Lecture(ctx, lecture)
	if e != nil {
		return nil, e
	}
	items, e := l.studyCourseCatalog(ctx, lecture)
	if e != nil {
		return nil, e
	}
	root, e := os.OpenRoot(l.Root)
	if e != nil {
		return nil, e
	}
	defer root.Close()
	byPath := map[string]CatalogItem{}
	for _, it := range items {
		byPath[it.Path] = it
	}
	out := []StudyCourseSource{}
	seen := map[string]bool{}
	add := func(s StudyCourseSource) {
		if len(out) < 12 && !seen[s.ID] {
			seen[s.ID] = true
			out = append(out, s)
		}
	}
	lectures, e := l.Store.Lectures(ctx, lec.CourseID)
	if e != nil {
		return nil, e
	}
	ids := []string{}
	for _, v := range lectures {
		ids = append(ids, v.ID)
	}
	if strings.TrimSpace(query) != "" {
		hits, e := l.SearchCourseware(ctx, ids, query, 12)
		if e != nil {
			return nil, e
		}
		for _, h := range hits {
			if it, ok := byPath[h.File]; ok {
				s := canvas.CatalogStudySource(it)
				s.Offset = h.Offset
				s.Snippet = h.Snippet
				s.Availability = "parsed"
				s.Representation = "parsed_markdown"
				add(s)
			}
		}
		hits2, e := l.Store.Search(ctx, query, lec.CourseID, 12)
		if e != nil {
			return nil, e
		}
		for _, h := range hits2 {
			for _, it := range items {
				if (h.Kind == "segment" && it.LectureID == h.LectureID && it.Category == "transcript" && it.FileType == "md") || (h.Kind == "note" && it.NoteID == h.NoteID) {
					s := canvas.CatalogStudySource(it)
					s.TimeStartMs = h.StartMs
					if h.Kind == "segment" {
						segs, _ := l.Store.Segments(ctx, it.LectureID, h.StartMs, h.StartMs+1)
						raw, err := canvas.ReadBoundedStudyFile(ctx, root, it.Path)
						if err != nil {
							continue
						}
						for _, seg := range segs {
							if seg.StartMs == h.StartMs {
								if at := strings.Index(string(raw), seg.Text); at >= 0 {
									s.Offset = canvas.TextUnits(string(raw[:at]))
								}
							}
						}
					}
					s.Snippet = h.Snippet
					s.Availability = "text"
					add(s)
				}
			}
		}
	}
	terms := searchTerms(query)
	for _, it := range items {
		if len(out) >= 12 {
			break
		}
		if strings.Contains(it.Path, "/study-assets/") {
			continue
		}
		match := len(terms) == 0
		for _, term := range terms {
			if strings.Contains(strings.ToLower(it.Name), term) {
				match = true
			}
		}
		s := canvas.CatalogStudySource(it)
		switch it.FileType {
		case "txt", "md", "srt", "vtt", "csv", "c", "h", "py":
			b, err := canvas.ReadBoundedStudyFile(ctx, root, it.Path)
			if err != nil || !utf8.Valid(b) {
				continue
			}
			text := string(b)
			for _, term := range terms {
				if idx := strings.Index(strings.ToLower(text), term); idx >= 0 {
					match = true
					s.Offset = canvas.TextUnits(strings.ToLower(text)[:idx])
					break
				}
			}
			s.Availability = "text"
			s.Snippet, _, _, _ = canvas.UTF16Range(text, s.Offset, 350)
		}
		if match {
			add(s)
		}
	}
	return out, nil
}
