package courses

import (
	"context"
	"os"
	"path"
	"path/filepath"
	"slices"
	"strings"

	"github.com/walkerkiller/coursive/daemon/internal/canvas"
	"github.com/walkerkiller/coursive/daemon/internal/store"
)

// LocalMaterial describes one recording, slide set, transcript or file of a
// course: what it is, whether this device holds it and what can be read from it.
type LocalMaterial struct {
	Path string `json:"path"` // inside the library
	// FolderPath is the same file inside the course materials folder, the
	// address canvas tools use.
	FolderPath string `json:"folder_path,omitempty"`
	Name       string `json:"name"`
	Kind       string `json:"kind"` // video, audio, slides, transcript, document, text, image, note, archive
	Role       string `json:"role,omitempty"`
	FileType   string `json:"file_type,omitempty"`
	LectureID  string `json:"lecture_id,omitempty"`
	NoteID     string `json:"note_id,omitempty"`
	Bytes      int64  `json:"bytes,omitempty"`
	Modified   int64  `json:"modified,omitempty"`
	Here       bool   `json:"here"`
	Pages      int    `json:"pages,omitempty"`
	Images     int    `json:"images,omitempty"`
	Segments   int    `json:"segments,omitempty"`
	DurationS  int64  `json:"duration_s,omitempty"`
	Parse      string `json:"parse,omitempty"` // done, failed or none, for documents a parser accepts
	// Uses names what an assistant or the learner can do with it now.
	Uses []string `json:"uses"`
}

// LectureMaterials sums up one lecture. Downloads lists the kinds its source
// still offers and this device lacks.
type LectureMaterials struct {
	ID        string         `json:"id"`
	Title     string         `json:"title"`
	Date      string         `json:"date,omitempty"`
	CanvasID  string         `json:"canvas_id,omitempty"`
	DurationS int64          `json:"duration_s,omitempty"`
	Here      map[string]int `json:"here"`
	Downloads []string       `json:"downloads,omitempty"`
}

type LocalMaterials struct {
	CourseID   string             `json:"course_id"`
	Course     string             `json:"course"`
	Folder     string             `json:"folder"` // course materials folder inside the library
	Lectures   []LectureMaterials `json:"lectures"`
	Items      []LocalMaterial    `json:"items"`
	Total      int                `json:"total"`
	NextOffset int                `json:"next_offset,omitempty"`
}

type LocalMaterialQuery struct {
	Lecture, Kind, Text string
	Offset, Limit       int
}

var materialKinds = map[string]string{
	"mp4": "video", "mkv": "video", "mov": "video", "webm": "video",
	"mp3": "audio", "wav": "audio", "m4a": "audio",
	"jpg": "image", "jpeg": "image", "png": "image", "webp": "image",
	"zip": "archive", "7z": "archive", "tar": "archive", "gz": "archive",
	"txt": "text", "md": "text", "csv": "text", "srt": "text", "vtt": "text",
	"c": "text", "h": "text", "py": "text", "ipynb": "text",
}

// LocalMaterials lists what the library holds for a course or one lecture. It
// joins the index with the files on disk and neither parses nor hashes them.
func (l *Service) LocalMaterials(ctx context.Context, courseID string, q LocalMaterialQuery) (LocalMaterials, error) {
	out := LocalMaterials{CourseID: courseID, Lectures: []LectureMaterials{}, Items: []LocalMaterial{}}
	if q.Offset < 0 || q.Limit < 0 || len(q.Text) > 400 {
		return out, canvas.ErrStudyInvalid
	}
	if q.Limit == 0 || q.Limit > 100 {
		q.Limit = 60
	}
	course, catalog, err := l.courseFiles(ctx, courseID)
	if err != nil {
		return out, err
	}
	out.Course = course.Title
	if course.Dir != "" {
		out.Folder = course.Dir + "/materials"
	}
	lectures, err := l.Store.Lectures(ctx, courseID)
	if err != nil {
		return out, err
	}
	if q.Lecture != "" && !slices.ContainsFunc(lectures, func(v store.Lecture) bool { return v.ID == q.Lecture }) {
		return out, fileProblem("这节课不属于这门课程")
	}
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return out, err
	}
	defer root.Close()

	files := map[string]canvas.CatalogItem{}
	for _, item := range catalog {
		if item.FileType != "canvas" {
			files[item.Path] = item
		}
	}
	all := []LocalMaterial{}
	summaries := map[string]LectureMaterials{}
	for _, lec := range lectures {
		// Every lecture's assets leave the catalog, so a lecture filter cannot
		// turn a slide image or a recording into a loose file.
		items, slides, err := l.lectureItems(ctx, root, lec, files)
		if err != nil {
			return out, err
		}
		if q.Lecture != "" && lec.ID != q.Lecture {
			continue
		}
		all = append(all, items...)
		row := LectureMaterials{ID: lec.ID, Title: lec.Title, Date: lec.Date, DurationS: lec.DurationS, Here: map[string]int{}}
		if row.CanvasID, err = l.CanvasForLecture(ctx, lec.ID); err != nil {
			return out, err
		}
		has := func(kind string) bool {
			return slices.ContainsFunc(items, func(v LocalMaterial) bool { return v.Kind == kind && v.Here })
		}
		if lec.HasPlayback && !has("video") {
			row.Downloads = append(row.Downloads, "video")
		}
		if !has("slides") && slides > 0 {
			row.Downloads = append(row.Downloads, "slides")
		}
		summaries[lec.ID] = row
	}
	for _, item := range catalog {
		if _, loose := files[item.Path]; loose && (q.Lecture == "" || item.LectureID == q.Lecture) {
			all = append(all, looseMaterial(item))
		}
	}

	order := map[string]int{}
	for i, lec := range lectures {
		order[lec.ID] = i
	}
	order[""] = len(lectures)
	slices.SortStableFunc(all, func(a, b LocalMaterial) int { return order[a.LectureID] - order[b.LectureID] })
	query := strings.ToLower(strings.TrimSpace(q.Text))
	matched := all[:0]
	for _, item := range all {
		if item.FolderPath, _ = strings.CutPrefix(item.Path, out.Folder+"/"); item.FolderPath == item.Path {
			item.FolderPath = ""
		}
		if row, ok := summaries[item.LectureID]; ok && item.Here {
			row.Here[item.Kind]++
		}
		if (q.Kind == "" || q.Kind == item.Kind) && (query == "" || strings.Contains(strings.ToLower(item.Name+" "+item.Path), query)) {
			matched = append(matched, item)
		}
	}
	out.Total = len(matched)
	start := min(q.Offset, len(matched))
	end := min(start+q.Limit, len(matched))
	out.Items = append(out.Items, matched[start:end]...)
	if end < len(matched) {
		out.NextOffset = end
	}
	// The first page of a plain listing covers every lecture. Later and filtered
	// pages name only the lectures they mention.
	overview := q.Offset == 0 && q.Kind == "" && query == ""
	for _, lec := range lectures {
		row, ok := summaries[lec.ID]
		if ok && (overview || slices.ContainsFunc(out.Items, func(v LocalMaterial) bool { return v.LectureID == lec.ID })) {
			out.Lectures = append(out.Lectures, row)
		}
	}
	return out, nil
}

// lectureItems describes a lecture's indexed assets and attached originals and
// removes them from files. It also counts the slides its source offers.
func (l *Service) lectureItems(ctx context.Context, root *os.Root, lec store.Lecture, files map[string]canvas.CatalogItem) ([]LocalMaterial, int, error) {
	assets, err := l.Store.Assets(ctx, lec.ID)
	if err != nil {
		return nil, 0, err
	}
	slides, err := l.Store.Slides(ctx, lec.ID)
	if err != nil {
		return nil, 0, err
	}
	out := []LocalMaterial{}
	transcript := false
	for _, a := range assets {
		item := LocalMaterial{Path: a.Path, Name: path.Base(a.Path), Kind: a.Kind, LectureID: lec.ID, Bytes: a.Bytes, Uses: []string{}}
		info, err := root.Stat(a.Path)
		item.Here = err == nil && info.IsDir() == (a.Kind == "slides")
		if item.Here {
			item.Modified = info.ModTime().Unix()
		}
		file, listed := files[a.Path]
		delete(files, a.Path)
		switch a.Kind {
		case "slides":
			for rel := range files {
				if strings.HasPrefix(rel, a.Path+"/") {
					delete(files, rel)
				}
			}
			for _, slide := range slides {
				if slide.Path != "" {
					item.Images++
				}
			}
			if item.Here && item.Images > 0 {
				item.Uses = append(item.Uses, "view_slides")
			}
		case "transcript":
			transcript = true
			item.FileType = extension(a.Path)
			item.Segments = lec.Segments
			if lec.Segments > 0 {
				item.Uses = append(item.Uses, "read_transcript")
			}
		case "courseware":
			meta := canvas.CoursewareInfo(a)
			item.Name = meta.Name
			item.Role = "courseware"
			if listed && file.Category != "other" {
				item.Role = file.Category
			}
			item.classify(item.Here)
			if CoursewareExts["."+item.FileType] {
				item.Parse = "none"
				if p := meta.Parse; p != nil && (p.State == "failed" || meta.ParseInput != "") {
					item.Parse, item.Pages = p.State, p.Pages
				}
				if item.Here && item.Parse == "done" {
					item.Uses = append(item.Uses, "read_parsed_text")
				} else if item.Here {
					item.Uses = append(item.Uses, "parse")
				}
			}
		case "video", "audio":
			item.FileType, item.DurationS = extension(a.Path), lec.DurationS
			if item.Here {
				item.Uses = append(item.Uses, "play")
				if lec.Segments == 0 {
					item.Uses = append(item.Uses, "transcribe")
				}
			}
		default:
			item.classify(item.Here)
		}
		out = append(out, item)
	}
	if !slices.ContainsFunc(assets, func(a store.Asset) bool { return a.Kind == "video" }) {
		if rec, err := l.Store.Recording(ctx, lec.ID); err == nil && rec.Size > 0 {
			// It has no library path. Players and transcription use the lecture.
			item := LocalMaterial{Name: filepath.Base(rec.Path), Kind: "video", FileType: extension(rec.Path), LectureID: lec.ID,
				Bytes: rec.Size, Modified: rec.Modified, DurationS: lec.DurationS, Uses: []string{}}
			if f, _, err := l.OpenRecording(ctx, lec.ID); err == nil {
				f.Close()
				item.Here = true
				item.Uses = append(item.Uses, "play")
				if lec.Segments == 0 {
					item.Uses = append(item.Uses, "transcribe")
				}
			}
			out = append(out, item)
		}
	}
	attached, err := l.LectureAttachments(ctx, lec)
	if err != nil {
		return nil, 0, err
	}
	for _, link := range attached {
		// A link holds a path inside the course materials folder.
		for rel, file := range files {
			if strings.HasSuffix(rel, "/materials/"+link.Path) {
				item := looseMaterial(file)
				item.LectureID, item.Role = lec.ID, link.Kind
				out = append(out, item)
				delete(files, rel)
			}
		}
	}
	for rel, file := range files {
		// The timed transcript already stands for its exported copies.
		if transcript && file.LectureID == lec.ID && file.Category == "transcript" {
			delete(files, rel)
		}
	}
	return out, len(slides), nil
}

func looseMaterial(file canvas.CatalogItem) LocalMaterial {
	item := LocalMaterial{Path: file.Path, Name: file.Name, Role: file.Category, LectureID: file.LectureID, NoteID: file.NoteID,
		Bytes: file.Bytes, Modified: file.Modified, Here: true, Uses: []string{}}
	item.classify(true)
	if file.NoteID != "" {
		item.Kind = "note"
	}
	return item
}

func extension(rel string) string {
	return strings.TrimPrefix(strings.ToLower(path.Ext(rel)), ".")
}

// classify derives the kind and direct uses of a file from its type.
func (m *LocalMaterial) classify(here bool) {
	m.FileType = extension(m.Path)
	m.Kind = materialKinds[m.FileType]
	if m.Kind == "" {
		m.Kind = "document"
	}
	if !here {
		return
	}
	switch m.FileType {
	case "pdf":
		m.Uses = append(m.Uses, "read_pages")
	case "ppt", "pptx":
		m.Uses = append(m.Uses, "read_pages", "read_office_text")
	case "doc", "docx":
		m.Uses = append(m.Uses, "read_office_text")
	case "txt", "md", "csv", "srt", "vtt", "c", "h", "py":
		m.Uses = append(m.Uses, "read_text")
	}
	switch m.Kind {
	case "image":
		m.Uses = append(m.Uses, "view_image")
	case "video", "audio":
		m.Uses = append(m.Uses, "transcribe")
	}
}
