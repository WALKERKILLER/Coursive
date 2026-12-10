package library

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"os"
	"path"
	"path/filepath"
	"strings"

	"github.com/walkerkiller/coursive/daemon/internal/canvasfiles"
	"github.com/walkerkiller/coursive/daemon/internal/store"
)

// CoursewareExts are the document types users can attach to a lecture.
var CoursewareExts = map[string]bool{
	".pdf": true, ".ppt": true, ".pptx": true, ".doc": true, ".docx": true,
	".xls": true, ".xlsx": true, ".png": true, ".jpg": true, ".jpeg": true, ".webp": true,
}

// ParseInfo records the MinerU result of one courseware file.
type ParseInfo struct {
	State string `json:"state"` // done | failed
	Pages int    `json:"pages,omitempty"`
	MD    string `json:"md,omitempty"` // library path of full.md
	Mode  string `json:"mode,omitempty"`
	Error string `json:"error,omitempty"`
	At    int64  `json:"at"`
}

type CoursewareMeta struct {
	Name          string     `json:"name"`
	Uploaded      bool       `json:"uploaded,omitempty"`
	Parse         *ParseInfo `json:"parse,omitempty"`
	ParseInput    string     `json:"parse_input_sha256,omitempty"`
	PreviousPaths []string   `json:"previous_paths,omitempty"`
}

// ParsedDir is where a courseware file's Markdown and images go.
func ParsedDir(rel string) string { return rel + ".parsed" }

var ErrCoursewareUnparsed = errors.New("这个课件还没有解析")
var ErrCoursewareUnverified = fmt.Errorf("%w：历史解析缺少原件版本，请在课件菜单中重新解析", ErrStudyConflict)
var ErrCoursewareStale = fmt.Errorf("%w：课件原件已变化，请重新解析", ErrStudyConflict)

func (m CoursewareMeta) parsedMarkdownPath(original string) (string, error) {
	if m.Parse == nil || m.Parse.State != "done" {
		return "", ErrCoursewareUnparsed
	}
	rel := m.Parse.MD
	if !canvasfiles.PortablePath(rel) || !strings.HasPrefix(rel, ParsedDir(original)+"/") {
		return "", ErrStudyInvalid
	}
	return rel, nil
}

func (m CoursewareMeta) openParsedMarkdown(root *os.Root, original string) (*os.File, error) {
	rel, err := m.parsedMarkdownPath(original)
	if err != nil {
		return nil, err
	}
	return courseFileOpen(root, rel)
}

// OpenParsedMarkdown opens a derivative verified against its registered original.
// The caller owns the returned file.
func (m CoursewareMeta) OpenParsedMarkdown(ctx context.Context, root *os.Root, original string) (*os.File, string, error) {
	f, err := m.openParsedMarkdown(root, original)
	if err != nil {
		return nil, "", err
	}
	input, err := m.checkParseInput(ctx, root, original)
	if err != nil {
		f.Close()
		return nil, "", err
	}
	return f, input, nil
}

func (m CoursewareMeta) checkParseInput(ctx context.Context, root *os.Root, original string) (string, error) {
	if m.ParseInput == "" {
		return "", ErrCoursewareUnverified
	}
	hash, _, err := courseFileVersion(ctx, root, original)
	if err != nil {
		return "", err
	}
	if hash != m.ParseInput {
		return "", ErrCoursewareStale
	}
	return hash, nil
}

// pageIndex maps MinerU content blocks to their zero-based pages.
type pageIndex []struct {
	Type string `json:"type"`
	Text string `json:"text"`
	Img  string `json:"img_path"`
	Page int    `json:"page_idx"`
}

// readPageIndex inspects the derivative directory independently of the Markdown.
// A unique readable sidecar contributes its raw bytes to study fingerprints even
// when it cannot establish a page.
func (m CoursewareMeta) readPageIndex(ctx context.Context, root *os.Root, original string, limit int64) (pageIndex, []byte) {
	rel, err := m.parsedMarkdownPath(original)
	if err != nil {
		return nil, nil
	}
	dir := path.Dir(rel)
	if checkedStudyDir(root, dir, false) != nil {
		return nil, nil
	}
	entries, err := fs.ReadDir(root.FS(), dir)
	if err != nil {
		return nil, nil
	}
	var indexName string
	for _, entry := range entries {
		if name := entry.Name(); strings.HasSuffix(name, "content_list.json") {
			if indexName != "" {
				return nil, nil
			}
			indexName = name
		}
	}
	if indexName == "" {
		return nil, nil
	}
	f, err := courseFileOpen(root, path.Join(dir, indexName))
	if err != nil {
		return nil, nil
	}
	defer f.Close()
	raw, err := readMaterialBytes(ctx, f, limit)
	if err != nil {
		return nil, nil
	}
	var pages pageIndex
	if json.Unmarshal(raw, &pages) != nil {
		return nil, raw
	}
	return pages, raw
}

// A zero limit reads the entire file.
func readMaterialBytes(ctx context.Context, f *os.File, limit int64) ([]byte, error) {
	reader := courseFileReader{ctx: ctx, file: f}
	if limit == 0 {
		return io.ReadAll(reader)
	}
	st, err := f.Stat()
	if err != nil {
		return nil, err
	}
	if st.Size() > limit {
		return nil, ErrStudyLimit
	}
	b, err := io.ReadAll(io.LimitReader(reader, limit+1))
	if err == nil && int64(len(b)) > limit {
		return nil, ErrStudyLimit
	}
	return b, err
}

// Courseware lists a lecture's courseware files with their parse state.
func (l *Library) Courseware(ctx context.Context, lectureID string) ([]store.Asset, error) {
	as, err := l.Store.Assets(ctx, lectureID)
	if err != nil {
		return nil, err
	}
	out := []store.Asset{}
	for _, a := range as {
		if a.Kind == "courseware" {
			out = append(out, a)
		}
	}
	return out, nil
}

func CoursewareInfo(a store.Asset) CoursewareMeta {
	var m CoursewareMeta
	json.Unmarshal(a.Meta, &m)
	if m.Name == "" {
		m.Name = filepath.Base(a.Path)
	}
	return m
}

// SetParse records a parse result on a courseware asset.
func (l *Library) SetParse(ctx context.Context, a store.Asset, p *ParseInfo) error {
	l.mirrorMu.Lock()
	defer l.mirrorMu.Unlock()
	return l.setParse(ctx, a, p, nil)
}

func (l *Library) setParse(ctx context.Context, a store.Asset, p *ParseInfo, publication *parsePublication) error {
	current, err := l.coursewareAt(ctx, a.LectureID, a.Path)
	if err != nil {
		return err
	}
	var inputHash string
	if publication != nil {
		inputHash = publication.inputHash
	}
	updated, err := coursewareWithParse(current, p, inputHash)
	if err != nil {
		return err
	}
	lec, err := l.Store.Lecture(ctx, current.LectureID)
	if err != nil {
		return err
	}
	course, err := l.Store.Course(ctx, lec.CourseID)
	if err != nil {
		return err
	}
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return err
	}
	defer root.Close()
	if !hasCleanCoursePath(course, lec.Dir) || !strings.HasPrefix(current.Path, lec.Dir+"/courseware/") {
		return ErrStudyInvalid
	}
	if publication != nil {
		hash, _, err := courseFileVersion(ctx, root, current.Path)
		if err != nil {
			return err
		}
		if hash != publication.inputHash {
			return ErrCoursewareStale
		}
		if err := checkedStudyDir(root, ParsedDir(current.Path), true); err != nil {
			return err
		}
	}
	changes := []store.CourseAssetChange{{Before: &current, After: &updated}}
	manifest, err := l.lectureAssetManifest(ctx, root, course, lec, changes, true)
	if err != nil {
		return err
	}
	var mirror *mirrorTx
	if publication == nil {
		mirror = l.beginMirror()
	} else {
		mirror = publication.mirror
	}
	err = l.Store.CommitCourseFiles(ctx, mirror.token(), changes, nil, func() error {
		if publication != nil {
			if err := mirror.move(root, mirror.j.CoursewareStage+"/output", path.Dir(p.MD)); err != nil {
				return err
			}
		}
		return mirror.replaceRooted(root, manifest.path, manifest.before, manifest.after)
	})
	if publication == nil {
		mirror.finish(ctx, err)
	}
	return err
}

func coursewareWithParse(a store.Asset, parse *ParseInfo, inputHash string) (store.Asset, error) {
	metadata, err := readCoursewareMetadata(a.Meta)
	if err != nil {
		return a, err
	}
	if parse == nil && inputHash == "" && metadata["parse"] == nil && metadata["parse_input_sha256"] == nil {
		return a, nil
	}
	if parse == nil {
		delete(metadata, "parse")
	} else {
		encoded, err := json.Marshal(parse)
		if err != nil {
			return a, err
		}
		metadata["parse"] = encoded
	}
	delete(metadata, "parse_input_sha256")
	if inputHash != "" {
		metadata["parse_input_sha256"], _ = json.Marshal(inputHash)
	}
	a.Meta, err = json.Marshal(metadata)
	return a, err
}

// OpenCourseImage serves unattended vision tools only regular image files in
// the courses tree. General media playback has its own authenticated surface.
func (l *Library) OpenCourseImage(rel string) (*os.File, error) {
	if !strings.HasPrefix(rel, "courses/") || !fs.ValidPath(rel) || strings.ContainsAny(rel, "\\:") {
		return nil, ErrStudyInvalid
	}
	switch strings.ToLower(filepath.Ext(rel)) {
	case ".jpg", ".jpeg", ".png", ".webp", ".gif", ".avif", ".bmp", ".tif", ".tiff":
	default:
		return nil, ErrStudyInvalid
	}
	dir, err := os.OpenRoot(l.Root)
	if err != nil {
		return nil, err
	}
	parts := strings.Split(rel, "/")
	for _, part := range parts[:len(parts)-1] {
		child, err := openRootedDirectory(dir, part)
		dir.Close()
		if err != nil {
			return nil, err
		}
		dir = child
	}
	defer dir.Close()
	return openRootedRegularFile(dir, parts[len(parts)-1])
}
