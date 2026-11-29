package library

import (
	"context"
	"database/sql"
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

// OpenParsedMarkdown checks a versioned derivative against its original. Legacy
// results have no recorded input hash. The caller owns the returned file.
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
		return "", nil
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

// ImportCourseware copies an uploaded document into the lecture's
// courseware/ folder and indexes it.
func (l *Library) ImportCourseware(ctx context.Context, lectureID, name string, r io.Reader, limit int64) (store.Asset, error) {
	l.mirrorMu.Lock()
	defer l.mirrorMu.Unlock()
	ext := strings.ToLower(filepath.Ext(name))
	if !CoursewareExts[ext] {
		return store.Asset{}, fmt.Errorf("不支持的文件类型 %s（支持 PDF、PPT、Word、Excel 和图片）", ext)
	}
	_, _, dir, err := l.EnsureLecture(ctx, lectureID)
	if err != nil {
		return store.Asset{}, err
	}
	stem := Sanitize(strings.TrimSuffix(filepath.Base(name), filepath.Ext(name)), "课件")
	if err := os.MkdirAll(l.Abs(dir+"/courseware"), 0o755); err != nil {
		return store.Asset{}, err
	}
	rel := dir + "/courseware/" + stem + ext
	for i := 2; ; i++ {
		_, aliasErr := l.Store.CoursewareAlias(ctx, rel)
		if _, err := os.Stat(l.Abs(rel)); errors.Is(err, os.ErrNotExist) && errors.Is(aliasErr, sql.ErrNoRows) {
			break
		} else if err != nil && !errors.Is(err, os.ErrNotExist) {
			return store.Asset{}, err
		} else if aliasErr != nil && !errors.Is(aliasErr, sql.ErrNoRows) {
			return store.Asset{}, aliasErr
		}
		rel = fmt.Sprintf("%s/courseware/%s (%d)%s", dir, stem, i, ext)
	}
	tmp := l.Abs(rel) + ".upload"
	f, err := os.Create(tmp)
	if err != nil {
		return store.Asset{}, err
	}
	n, err := io.Copy(f, io.LimitReader(r, limit+1))
	f.Close()
	switch {
	case err != nil:
		os.Remove(tmp)
		return store.Asset{}, err
	case n > limit:
		os.Remove(tmp)
		return store.Asset{}, fmt.Errorf("文件超过 %d MB", limit>>20)
	case n == 0:
		os.Remove(tmp)
		return store.Asset{}, errors.New("文件是空的")
	}
	if err := os.Rename(tmp, l.Abs(rel)); err != nil {
		return store.Asset{}, err
	}
	meta, _ := json.Marshal(CoursewareMeta{Name: filepath.Base(name), Uploaded: true})
	a := store.Asset{LectureID: lectureID, Kind: "courseware", Path: rel, Bytes: n, Meta: meta}
	if err := l.Store.PutAsset(ctx, a); err != nil {
		return a, err
	}
	return a, l.WriteLectureJSON(ctx, lectureID)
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
	var metadata map[string]json.RawMessage
	if err := json.Unmarshal(current.Meta, &metadata); err != nil || metadata == nil {
		return ErrStudyInvalid
	}
	if p == nil {
		delete(metadata, "parse")
	} else {
		metadata["parse"], err = json.Marshal(p)
		if err != nil {
			return err
		}
	}
	delete(metadata, "parse_input_sha256")
	if publication != nil {
		metadata["parse_input_sha256"], _ = json.Marshal(publication.inputHash)
	}
	updated := current
	updated.Meta, err = json.Marshal(metadata)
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
	manifest, err := l.coursewareManifest(ctx, root, course, lec, changes)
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
			if err := mirror.move(root, mirror.j.ParseStage+"/output", path.Dir(p.MD)); err != nil {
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

func (l *Library) coursewareManifest(ctx context.Context, root *os.Root, course store.Course, lec store.Lecture, changes []store.CourseAssetChange) (courseFileManifest, error) {
	if _, err := root.Lstat(lec.Dir + "/lecture.json"); errors.Is(err, os.ErrNotExist) {
		// Rebuild the base projection from the current index.
		if err := checkedStudyDir(root, lec.Dir, false); err != nil {
			return courseFileManifest{}, err
		}
		if err := l.WriteLectureJSON(ctx, lec.ID); err != nil {
			return courseFileManifest{}, err
		}
	} else if err != nil {
		return courseFileManifest{}, err
	}
	manifests, err := l.courseFileManifests(ctx, root, course, []string{lec.ID}, changes)
	if err != nil {
		return courseFileManifest{}, err
	}
	return manifests[0], nil
}

// RemoveCourseware deletes one courseware file and its parsed output.
func (l *Library) RemoveCourseware(ctx context.Context, lectureID, rel string) (int64, error) {
	l.mirrorMu.Lock()
	defer l.mirrorMu.Unlock()
	as, err := l.Courseware(ctx, lectureID)
	if err != nil {
		return 0, err
	}
	for _, a := range as {
		if a.Path != rel {
			continue
		}
		freed := l.DiskUsage(a.Path) + l.DiskUsage(ParsedDir(a.Path))
		os.Remove(l.Abs(a.Path))
		os.RemoveAll(l.Abs(ParsedDir(a.Path)))
		if err := l.Store.DeleteAsset(ctx, lectureID, "courseware", a.Path); err != nil {
			return freed, err
		}
		return freed, l.WriteLectureJSON(ctx, lectureID)
	}
	return 0, fmt.Errorf("没有这个课件")
}
