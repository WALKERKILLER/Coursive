package server

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"path"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"time"
	"unicode/utf16"

	board "github.com/walkerkiller/coursive/daemon/internal/canvas"
	"github.com/walkerkiller/coursive/daemon/internal/courses"
	"github.com/walkerkiller/coursive/daemon/internal/office"
	"github.com/walkerkiller/coursive/daemon/internal/store"
)

type catalogInput struct {
	Page            int      `json:"page,omitempty"`
	ExpectedVersion string   `json:"expected_fingerprint,omitempty"`
	Canvas          string   `json:"canvas_id"`
	Course          string   `json:"course_id"`
	Lecture         string   `json:"lecture_id"`
	Query           string   `json:"query"`
	Path            string   `json:"path"`
	Offset          int      `json:"offset"`
	Limit           int      `json:"limit"`
	From            int64    `json:"from_ms"`
	To              int64    `json:"to_ms"`
	Kinds           []string `json:"kinds"`
	Kind            string   `json:"kind"`
}
type evidenceRead struct {
	ImageHash string                     `json:"image_hash,omitempty"`
	Tool      string                     `json:"tool"`
	Canvas    string                     `json:"canvas"`
	Args      catalogInput               `json:"args,omitempty"`
	Selection *board.StudyContextRequest `json:"selection,omitempty"`
	Version   string                     `json:"version"`
	Anchor    board.StudyAnchor          `json:"anchor"`
}
type evidenceLease struct {
	Session string
	Task    string
	Until   time.Time
	Read    evidenceRead
}
type evidenceStore struct {
	mu    sync.Mutex
	items map[[32]byte]evidenceLease
}

func (s *evidenceStore) issue(session, task string, until time.Time, read evidenceRead) (string, error) {
	if read.Tool == "" || read.Canvas == "" || read.Version == "" || read.Anchor.ID == "" {
		return "", board.ErrStudyInvalid
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.items == nil {
		s.items = make(map[[32]byte]evidenceLease)
	}
	for k, l := range s.items {
		if !time.Now().Before(l.Until) {
			delete(s.items, k)
		}
	}
	if len(s.items) >= 4096 {
		return "", board.ErrStudyLimit
	}
	token := rand.Text()
	s.items[sha256.Sum256([]byte(token))] = evidenceLease{session, task, until, read}
	return token, nil
}
func digest(data []byte) string { h := sha256.Sum256(data); return hex.EncodeToString(h[:]) }
func (s *Server) appCatalog(w http.ResponseWriter, r *http.Request, g appGrant, name string) (any, error) {
	var q catalogInput
	if e := deskBody(w, r, &q); e != nil {
		return nil, e
	}
	if q.Offset < 0 || q.Offset > 1000000 || q.Limit < 0 || len(q.Query) > 1024 || len(q.Kinds) > 16 {
		return nil, board.ErrStudyInvalid
	}
	ctx := r.Context()
	limit := q.Limit
	if limit == 0 {
		limit = 40
	}
	if name != "read_material_passage" && limit > 200 {
		return nil, board.ErrStudyLimit
	}
	if g.Canvas != "" && q.Canvas != "" && g.Canvas != q.Canvas {
		return nil, apiError{403, "画布超出授权范围"}
	}
	if q.Canvas == "" {
		q.Canvas = g.Canvas
	}
	switch name {
	case "list_canvases":
		rows, e := s.Lib.Boards.ListCanvases(ctx, q.Course, q.Query, 0)
		if e != nil {
			return nil, e
		}
		if g.Canvas != "" {
			rows = slices.DeleteFunc(rows, func(v board.CanvasSummary) bool { return v.ID != g.Canvas })
		}
		offset := min(q.Offset, len(rows))
		return rows[offset:min(offset+limit, len(rows))], nil
	case "list_courses":
		rows, e := s.St.Courses(ctx)
		if e != nil {
			return nil, e
		}
		out := []map[string]string{}
		var packs []string
		if g.Canvas != "" {
			c, e := s.Lib.Boards.CanvasSummaryOf(ctx, g.Canvas)
			if e != nil {
				return nil, e
			}
			packs = c.PackIDs
		}
		for _, v := range rows {
			if (g.Canvas == "" || slices.Contains(packs, v.ID)) && containsQuery(v.Title, q.Query) {
				out = append(out, map[string]string{"id": v.ID, "title": v.Title})
				if len(out) >= limit {
					break
				}
			}
		}
		return out, nil
	case "list_lectures":
		if q.Course == "" {
			return nil, board.ErrStudyInvalid
		}
		if g.Canvas != "" {
			if e := s.checkCourse(ctx, g.Canvas, q.Course); e != nil {
				return nil, e
			}
		}
		rows, e := s.St.Lectures(ctx, q.Course)
		if e != nil {
			return nil, e
		}
		out := []map[string]any{}
		for _, v := range rows {
			if containsQuery(v.Title, q.Query) {
				out = append(out, map[string]any{"id": v.ID, "course_id": v.CourseID, "title": v.Title, "date": v.Date, "video_ready": slices.Contains(v.Assets, "video"), "transcript_ready": v.Segments > 0})
				if len(out) >= limit {
					break
				}
			}
		}
		return out, nil
	case "list_local_materials":
		return s.deskLocalMaterials(ctx, g, q)
	case "search_library":
		if g.Canvas != "" && q.Course != "" {
			if e := s.checkCourse(ctx, g.Canvas, q.Course); e != nil {
				return nil, e
			}
		}
		s.bridge.mu.Unlock()
		out, e := s.Lib.Boards.ScopedUnifiedSearch(ctx, q.Query, q.Canvas, q.Course, q.Kinds, limit)
		s.bridge.mu.Lock()
		if !s.currentWorkspace(r, g) {
			return nil, apiError{401, "画布授权已失效"}
		}
		if e != nil {
			return nil, e
		}
		// Imported originals share the folder picker's live read contract, including
		// external filesystem edits. Discovery exposes a path, never a proof.
		if g.Canvas != "" && strings.TrimSpace(q.Query) != "" && (len(q.Kinds) == 0 || slices.Contains(q.Kinds, "material")) && len(out) < limit {
			folder, err := s.Lib.Boards.BrowseDeskFolder(ctx, g.Canvas, "", q.Query)
			if err != nil {
				return nil, err
			}
			for _, item := range folder.Items {
				if !item.Directory {
					out = append(out, store.UnifiedHit{Kind: "material", CanvasID: g.Canvas, Title: path.Base(item.Path), Path: item.Path})
					if len(out) >= limit {
						break
					}
				}
			}
		}
		return out, nil
	case "list_folder", "read_transcript", "read_material_passage":
		if g.Canvas == "" || g.Canvas != q.Canvas {
			return nil, apiError{403, "请先确认打开目标画布"}
		}
		if name == "list_folder" {
			v, e := s.Lib.Boards.BrowseDeskFolder(ctx, q.Canvas, q.Path, q.Query)
			if e != nil {
				return nil, e
			}
			return map[string]any{"path": v.Path, "items": v.Items, "truncated": v.Truncated}, nil
		}
		// Hash and parse the pinned original outside the shared approval lock.
		s.bridge.mu.Unlock()
		proof, text, e := s.readEvidence(ctx, g.Canvas, name, q)
		s.bridge.mu.Lock()
		if !s.currentWorkspace(r, g) {
			return nil, apiError{401, "画布授权已失效"}
		}
		if e != nil {
			return nil, e
		}
		token, e := s.bridge.proofs.issue(g.Session, g.Task, g.Until, proof)
		if e != nil {
			return nil, e
		}
		return map[string]any{"text": text, "anchor": proof.Anchor, "source_token": token, "original_fingerprint": proof.Version}, nil
	}
	return nil, apiError{404, "未知的本机工具"}
}

// deskMaterialUses tells an external assistant which tool serves each use. A
// use without an entry is available to the learner in the app only.
var deskMaterialUses = map[string]string{
	"read_transcript":  "read_transcript(canvas_id, lecture_id, from_ms, to_ms)",
	"read_pages":       "read_material_page(canvas_id, path=folder_path, page)",
	"read_text":        "read_material_passage(canvas_id, path=folder_path, offset)",
	"read_office_text": "read_material_passage(canvas_id, path=folder_path, offset)",
	"transcribe":       "request_material_prepare(canvas_id, path=folder_path, action=asr_full)",
	"parse":            "request_material_prepare(canvas_id, path=folder_path, action=mineru)",
	"download":         "request_lecture_download(lecture_ids, kinds)",
	// read_material_passage has its own parse of a PDF and cannot open the one
	// the app made, so the pages are what this client can read.
	"read_parsed_text": "in the app only; read a PDF or slides by page with read_material_page(canvas_id, path=folder_path, page)",
}

func (s *Server) deskLocalMaterials(ctx context.Context, g appGrant, q catalogInput) (any, error) {
	if q.Lecture != "" {
		lec, err := s.St.Lecture(ctx, q.Lecture)
		if err != nil {
			return nil, apiError{404, "课次不存在"}
		}
		if q.Course != "" && q.Course != lec.CourseID {
			return nil, board.ErrStudyInvalid
		}
		q.Course = lec.CourseID
	}
	if q.Course == "" {
		return nil, badRequest("请指定 course_id 或 lecture_id")
	}
	if err := s.checkCourse(ctx, g.Canvas, q.Course); err != nil {
		return nil, err
	}
	found, err := s.Lib.Courses.LocalMaterials(ctx, q.Course, courses.LocalMaterialQuery{Lecture: q.Lecture, Kind: q.Kind, Text: q.Query, Offset: q.Offset, Limit: q.Limit})
	if err != nil {
		return nil, err
	}
	out := struct {
		courses.LocalMaterials
		// Only full trust reveals where the originals are, so that a local
		// assistant can open them with its own tools.
		Directory string            `json:"directory,omitempty"`
		How       map[string]string `json:"how"`
	}{LocalMaterials: found, How: map[string]string{}}
	if s.bridge.trust.Mode == "full" && found.Folder != "" {
		out.Directory = filepath.Join(s.Lib.Root, filepath.FromSlash(found.Folder))
	}
	need := func(use string) {
		if call := deskMaterialUses[use]; call != "" {
			out.How[use] = call
		} else {
			out.How[use] = "in the app only"
		}
	}
	for _, item := range found.Items {
		for _, use := range item.Uses {
			need(use)
		}
	}
	for _, lec := range found.Lectures {
		if len(lec.Downloads) > 0 {
			need("download")
		}
	}
	return out, nil
}

// currentWorkspace revalidates authority after a read that released bridge.mu.
func (s *Server) currentWorkspace(r *http.Request, g appGrant) bool {
	s.refreshDeskPolicy()
	current, ok := s.bridge.grants[appBearer(r)]
	if g.Headless {
		return ok && current.View == "" && current.Session == g.Session && time.Now().Before(current.Until) && s.trustedDeskTarget(r.Context(), g.Canvas)
	}
	g.Until = current.Until // A parallel successful read may have renewed this same grant.
	return ok && current == g && time.Now().Before(current.Until) && s.activeDesk().epoch == g.View
}
func containsQuery(value, query string) bool {
	return strings.Contains(strings.ToLower(value), strings.ToLower(strings.TrimSpace(query)))
}
func (s *Server) checkCourse(ctx context.Context, canvas, course string) error {
	if course != "" && canvas != "" && canvas == s.courseTarget(course) {
		_, e := s.St.Course(ctx, course)
		return e
	}
	c, e := s.Lib.Boards.CanvasSummaryOf(ctx, canvas)
	if e != nil {
		return e
	}
	if !slices.Contains(c.PackIDs, course) {
		return apiError{403, "课程超出画布授权范围"}
	}
	return nil
}
func (s *Server) readEvidence(ctx context.Context, canvas, name string, q catalogInput) (evidenceRead, string, error) {
	p := evidenceRead{Tool: name, Canvas: canvas, Args: q}
	_, raw, e := s.Lib.Boards.ResolveCanvas(canvas)
	if e != nil {
		return p, "", e
	}
	a := board.StudyAnchor{WorkspaceID: raw}
	var text string
	switch name {
	case "read_transcript":
		lec, e := s.St.Lecture(ctx, q.Lecture)
		if e != nil {
			return p, "", apiError{404, "课次不存在"}
		}
		if e = s.checkCourse(ctx, canvas, lec.CourseID); e != nil {
			return p, "", e
		}
		if q.To == 0 {
			q.To = q.From + 60000
		}
		if q.From < 0 || q.To <= q.From || q.To-q.From > 180000 {
			return p, "", board.ErrStudyInvalid
		}
		rows, e := s.St.DB.QueryContext(ctx, "SELECT idx,start_ms,end_ms,text FROM segments WHERE lecture_id=? ORDER BY idx", q.Lecture)
		if e != nil {
			return p, "", e
		}
		defer rows.Close()
		hash := sha256.New()
		enc := json.NewEncoder(hash)
		var excerpt strings.Builder
		for rows.Next() {
			var idx int
			var from, to int64
			var body string
			if e = rows.Scan(&idx, &from, &to, &body); e != nil {
				return p, "", e
			}
			if e = enc.Encode([]any{idx, from, to, body}); e != nil {
				return p, "", e
			}
			if to > q.From && from < q.To {
				if excerpt.Len()+len(body) > 32000 {
					return p, "", board.ErrStudyLimit
				}
				if excerpt.Len() > 0 {
					excerpt.WriteByte('\n')
				}
				excerpt.WriteString(body)
			}
		}
		if e = rows.Err(); e != nil {
			return p, "", e
		}
		text = excerpt.String()
		p.Version = hex.EncodeToString(hash.Sum(nil))
		if q.ExpectedVersion != "" && q.ExpectedVersion != p.Version {
			return p, "", apiError{412, "转写已变更"}
		}
		a.Kind = "video"
		a.ObjectID = "lecture"
		a.SourceLectureID = q.Lecture
		a.TimeStartMs = q.From
		a.TimeEndMs = q.To
		a.Fingerprint = p.Version
	case "read_material_passage":
		if q.Limit == 0 {
			q.Limit = 2000
		}
		if q.Limit > 3000 || q.Offset < 0 {
			return p, "", board.ErrStudyLimit
		}
		file, e := s.Lib.Boards.OpenFolderMaterial(ctx, canvas, q.Path)
		if e != nil {
			return p, "", e
		}
		defer file.Close()
		stamp, e := file.Stat()
		if e != nil {
			return p, "", e
		}
		h := sha256.New()
		if _, e = io.Copy(h, file); e != nil {
			return p, "", e
		}
		p.Version = hex.EncodeToString(h.Sum(nil))
		if q.ExpectedVersion != "" && q.ExpectedVersion != p.Version {
			return p, "", apiError{412, "原件已变更"}
		}
		if _, e = file.Seek(0, 0); e != nil {
			return p, "", e
		}
		a.Kind = "text"
		a.OriginalPath = q.Path
		a.Start = q.Offset
		switch strings.ToLower(path.Ext(q.Path)) {
		case ".doc", ".docx", ".ppt", ".pptx":
			body, e := office.Read(ctx, file, strings.ToLower(path.Ext(q.Path)))
			if e != nil {
				return p, "", e
			}
			units := utf16.Encode([]rune(body))
			if q.Offset >= len(units) || utf16.IsSurrogate(rune(units[q.Offset])) && units[q.Offset] >= 0xdc00 {
				return p, "", board.ErrStudyInvalid
			}
			end := min(len(units), q.Offset+q.Limit)
			if end < len(units) && units[end] >= 0xdc00 && units[end] <= 0xdfff {
				end--
			}
			a.End = end
			text = string(utf16.Decode(units[q.Offset:end]))
			a.Fingerprint = p.Version
		default:
			part, e := s.Lib.Boards.MaterialPassage(ctx, canvas, q.Path, q.Offset, q.Limit, s.deskParser())
			if errors.Is(e, board.ErrCoursewareUnparsed) {
				return p, "", apiError{409, "资料尚未解析"}
			}
			if e != nil {
				return p, "", e
			}
			a.End = part.End
			a.Fingerprint = part.Fingerprint
			text = part.Text
		}
		again, e := s.Lib.Boards.OpenFolderMaterial(ctx, canvas, q.Path)
		if e != nil {
			return p, "", e
		}
		defer again.Close()
		current, e := again.Stat()
		if e != nil {
			return p, "", e
		}
		if !os.SameFile(stamp, current) || stamp.Size() != current.Size() || !stamp.ModTime().Equal(current.ModTime()) {
			return p, "", apiError{412, "资料已变更，请重新读取"}
		}
	default:
		return p, "", board.ErrStudyInvalid
	}
	if strings.TrimSpace(text) == "" {
		return p, "", apiError{404, "此区间没有可读内容"}
	}
	a.ID = "mcp-" + digest([]byte(fmt.Sprintf("%s|%s|%s|%d|%d|%d|%d|%s", canvas, q.Lecture, q.Path, a.Start, a.End, a.TimeStartMs, a.TimeEndMs, p.Version)))[:24]
	quote := []rune(text)
	a.Quote = string(quote[:min(len(quote), 160)])
	p.Anchor = a
	p.Args = q
	return p, text, nil
}
