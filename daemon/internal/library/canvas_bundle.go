package library

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"github.com/walkerkiller/coursive/daemon/internal/spaces"
	"io"
	"io/fs"
	"os"
	"path"
	"slices"
	"sort"
	"strings"

	"github.com/walkerkiller/coursive/daemon/internal/canvasbundle"

	"github.com/walkerkiller/coursive/daemon/internal/vault"
)

// bundleSelf stands for the exported canvas wherever a workspace id names it.
const bundleSelf = "bundle:self"

// bundleSnapshot names archive members independently of the canvas folder.
type bundleSnapshot struct {
	title    string
	revision int64
	base     string
	err      error
	refs     map[string]string
	json     map[string][]byte
	files    map[string]func() (io.ReadCloser, error)
}

func isVideoFile(rel string) bool {
	return slices.Contains([]string{".mp4", ".mov", ".m4v", ".mkv", ".webm", ".avi", ".ts"}, strings.ToLower(path.Ext(rel)))
}

// remapJSON rewrites every string value; field is the key holding it.
func remapJSON(raw []byte, rewrite func(field, s string) (string, error)) ([]byte, error) {
	var v any
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.UseNumber()
	if err := dec.Decode(&v); err != nil {
		return nil, ErrStudyInvalid
	}
	if dec.Decode(new(any)) != io.EOF {
		return nil, ErrStudyInvalid
	}
	var visit func(v any, field string) (any, error)
	visit = func(v any, field string) (any, error) {
		switch a := v.(type) {
		case string:
			return rewrite(field, a)
		case map[string]any:
			for k, value := range a {
				next, err := visit(value, k)
				if err != nil {
					return nil, err
				}
				a[k] = next
			}
		case []any:
			for i, value := range a {
				next, err := visit(value, field)
				if err != nil {
					return nil, err
				}
				a[i] = next
			}
		}
		return v, nil
	}
	out, err := visit(v, "")
	if err != nil {
		return nil, err
	}
	return json.Marshal(out)
}

func pathField(field string) bool {
	return slices.Contains([]string{"path", "source", "resource", "image", "file"}, field)
}

// portableCard turns a card into one a notebook on another library accepts:
// lecture-only types become text, linked notes carry their text, and files
// outside the canvas's own copies are dropped. A recording without its file
// becomes a text card with its title.
func (l *Library) portableCard(ctx context.Context, root *os.Root, ref canvasRef, c *StudyObject, withMedia bool, snap *bundleSnapshot) error {
	prefix := ref.dir + "/study-assets/"
	member := func(p string) string {
		if strings.HasPrefix(p, "materials/") {
			g := l.Native.Snapshot()
			m, e := g.ResolveMaterial(ref.id, p)
			if e != nil {
				snap.err = e
				return ""
			}
			if !withMedia && isVideoFile(p) {
				return ""
			}
			name := "assets/media/" + m.Hash + strings.ToLower(path.Ext(p))
			snap.files[name] = func() (io.ReadCloser, error) { return g.OpenMaterial(root, ref.id, p) }
			snap.refs[m.ID] = name
			return name
		}
		tail, ok := strings.CutPrefix(p, prefix)
		if !ok || !withMedia && isVideoFile(tail) {
			return ""
		}
		return "assets/" + tail
	}
	media := func(rel string, open func() (io.ReadCloser, error)) string {
		name := "assets/media/" + studyHash(rel)[:16] + strings.ToLower(path.Ext(rel))
		snap.files[name] = open
		return name
	}
	offline := func() {
		c.Type, c.Generation, c.Path, c.Source = "text", "offline-video", "", ""
		flattenCard(c)
	}
	if c.Generation == "linked-note" || c.Generation == "lesson-note" {
		if c.DocumentID != "" {
			n, err := l.Store.Note(ctx, c.DocumentID)
			if err == nil {
				c.Text = n.Body
			}
		}
		c.Generation, c.DocumentID = "", ""
	}
	switch c.Type {
	case "lecture":
		c.Type, c.Path = "video", ""
		if withMedia && ref.kind == "lecture" {
			assets, err := l.Store.Assets(ctx, ref.raw)
			if err != nil {
				return err
			}
			for _, a := range assets {
				if a.Kind != "video" || checkedStudyDir(root, path.Dir(a.Path), false) != nil {
					continue
				}
				if st, err := root.Lstat(a.Path); err != nil || !st.Mode().IsRegular() {
					continue
				}
				rel := a.Path
				if local, ok := strings.CutPrefix(rel, l.Native.Snapshot().Spaces[ref.space].Dir()+"/"); ok && strings.HasPrefix(local, "materials/") {
					c.Path = member(local)
				} else {
					c.Path = media(rel, func() (io.ReadCloser, error) { return vault.OpenFile(root, rel) })
				}
				break
			}
		}
	case "video":
		if c.Path == "" && c.OriginalPath != "" && withMedia && ref.kind == "lecture" {
			lecture, rel := ref.raw, c.OriginalPath
			f, err := l.StudyCourseSource(ctx, lecture, rel)
			if err == nil {
				f.Close()
				c.Path = media(rel, func() (io.ReadCloser, error) { return l.StudyCourseSource(ctx, lecture, rel) })
			} else if ctx.Err() != nil {
				return ctx.Err()
			}
		} else {
			c.Path = member(c.Path)
		}
	case "note", "explanation", "knowledge", "practice":
		flattenCard(c)
	default:
		c.Path = member(c.Path)
		c.Source = member(c.Source)
	}
	switch {
	case c.Type == "video" && c.Path == "":
		offline()
	case (c.Type == "image" || c.Type == "pdf") && c.Path == "", c.Type == "pdfdoc" && c.Source == "":
		c.Path, c.Source = "", ""
		flattenCard(c)
	}
	c.OriginalPath, c.SourceLectureID, c.Origin = "", "", nil
	for i := range c.Sources {
		a := &c.Sources[i]
		a.SourceLectureID, a.OriginalPath = "", ""
		if a.WorkspaceID == ref.id || a.WorkspaceID == ref.raw {
			a.WorkspaceID = bundleSelf
		} else {
			a.WorkspaceID = ""
		}
	}
	if c.OriginAnchor != nil {
		p := member(c.OriginAnchor.Source)
		if p == "" {
			c.OriginAnchor = nil
		} else {
			c.OriginAnchor.Source = p
		}
	}
	return snap.err
}

func (l *Library) snapshotBundle(ctx context.Context, id string, withMedia bool) (bundleSnapshot, *os.Root, error) {
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
	snap := bundleSnapshot{refs: map[string]string{}, json: map[string][]byte{}, files: map[string]func() (io.ReadCloser, error){}}
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return snap, nil, err
	}
	fail := func(err error) (bundleSnapshot, *os.Root, error) {
		root.Close()
		return snap, nil, err
	}
	ref, err := l.canvasRefLocked(ctx, root, id)
	if err != nil {
		return fail(err)
	}
	snap.title = ref.title
	if snap.title == "" {
		snap.title = UntitledCanvas
	}
	d, err := readStudy(root, ref.dir)
	if err != nil {
		return fail(err)
	}
	snap.revision, snap.base = d.Revision, d.BaseHash
	for i := range d.Objects {
		if err = l.portableCard(ctx, root, ref, &d.Objects[i], withMedia, &snap); err != nil {
			return fail(err)
		}
	}
	d.Revision, d.BaseHash, d.DeskDecisions, d.AppliedRuns = 0, "", nil, nil
	if snap.json["document.json"], err = json.Marshal(d); err != nil {
		return fail(err)
	}
	memory, err := readCanvasMemory(root, ref.dir)
	if err != nil {
		return fail(err)
	}
	if projectCanvasMemory(&memory, d); len(memory.Cards) > 0 {
		memory.Revision, memory.Clusters = 0, nil
		if snap.json["memory.json"], err = json.Marshal(memory); err != nil {
			return fail(err)
		}
	}
	// Copies under study-assets travel as they are, except JSON records that
	// name files by their library path.
	prefix := ref.dir + "/study-assets/"
	rewrite := func(field, s string) (string, error) {
		if tail, ok := strings.CutPrefix(s, prefix); ok && pathField(field) {
			if !withMedia && isVideoFile(tail) {
				return "", nil
			}
			return "assets/" + tail, nil
		}
		switch field {
		case "materialId":
			return snap.refs[s], nil
		case "spaceId":
			return bundleSelf, nil
		case "canvasId", "workspace_id":
			if s == ref.id || s == ref.raw {
				return bundleSelf, nil
			}
			return "", nil
		case "source_lecture_id", "original_path":
			return "", nil
		}
		return s, nil
	}
	snap.json["document.json"], err = remapJSON(snap.json["document.json"], func(field, value string) (string, error) {
		if value == bundleSelf {
			return value, nil
		}
		return rewrite(field, value)
	})
	if err != nil {
		return fail(err)
	}
	err = walkCanvasFiles(root, ref.dir+"/study-assets", func(file string) error {
		rel := strings.TrimPrefix(file, prefix)
		if strings.HasSuffix(rel, ".tmp") || !withMedia && isVideoFile(rel) {
			return nil
		}
		name := "assets/" + rel
		if !strings.HasPrefix(rel, "attachments/") || path.Ext(rel) != ".json" {
			snap.files[name] = func() (io.ReadCloser, error) { return root.Open(file) }
			return nil
		}
		raw, err := readCanvasJSON(root, file, StudyAttachmentLimit)
		if err == nil {
			snap.json[name], err = remapJSON(raw, rewrite)
		}
		return err
	})
	if err != nil {
		return fail(err)
	}
	err = l.Native.Snapshot().WalkTrees(ref.id, func(conv spaces.Conversation, file string) error {
		name := conv.Key(l.Native.Snapshot().Format) + ".json"
		raw, err := readCanvasJSON(root, file, StudyDocumentLimit)
		if err == nil {
			// Exclude names and digests too, including inactive versions.
			var conversation map[string]any
			dec := json.NewDecoder(bytes.NewReader(raw))
			dec.UseNumber()
			if dec.Decode(&conversation) != nil || dec.Decode(new(any)) != io.EOF {
				return ErrStudyInvalid
			}
			for _, key := range []string{"turns", "inactiveTurns"} {
				turns, _ := conversation[key].([]any)
				for _, v := range turns {
					turn, _ := v.(map[string]any)
					delete(turn, "files")
				}
			}
			clean, e := json.Marshal(conversation)
			if e != nil {
				return e
			}
			snap.json["conversations/"+name], err = remapJSON(clean, rewrite)
		}
		return err
	})
	if err != nil {
		return fail(err)
	}
	return snap, root, nil
}

// walkCanvasFiles visits the regular files under rel, skipping hidden names
// and refusing links.
func walkCanvasFiles(root *os.Root, rel string, visit func(string) error) error {
	if err := checkedStudyDir(root, rel, false); errors.Is(err, os.ErrNotExist) {
		return nil
	} else if err != nil {
		return err
	}
	return fs.WalkDir(root.FS(), rel, func(file string, entry fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if file == rel+"/chat-attachments" && path.Base(rel) == "study-assets" {
			if entry.IsDir() {
				return fs.SkipDir
			}
			return nil
		}
		if strings.HasPrefix(entry.Name(), ".") {
			if entry.IsDir() {
				return fs.SkipDir
			}
			return nil
		}
		if entry.Type()&fs.ModeSymlink != 0 {
			return ErrStudyInvalid
		}
		if entry.IsDir() {
			return nil
		}
		if !entry.Type().IsRegular() {
			return ErrStudyInvalid
		}
		return visit(file)
	})
}

func readCanvasJSON(root *os.Root, rel string, limit int64) ([]byte, error) {
	st, err := root.Lstat(rel)
	if err != nil {
		return nil, err
	}
	if !st.Mode().IsRegular() {
		return nil, ErrStudyInvalid
	}
	if st.Size() > limit {
		return nil, ErrStudyLimit
	}
	return root.ReadFile(rel)
}

// ExportCanvasBundle writes a canvas as a .coursive package. Without media,
// recordings are left out and their cards keep only their titles.
func (l *Library) ExportCanvasBundle(ctx context.Context, id string, withMedia bool, w io.Writer) (string, error) {
	return l.ExportCanvasBundleAt(ctx, id, withMedia, w, -1, "")
}

func (l *Library) ExportCanvasBundleAt(ctx context.Context, id string, withMedia bool, w io.Writer, revision int64, base string) (string, error) {
	snap, root, err := l.snapshotBundle(ctx, id, withMedia)
	if err != nil {
		return "", err
	}
	defer root.Close()
	if (revision >= 0 && snap.revision != revision) || (base != "" && snap.base != base) {
		return "", ErrStudyConflict
	}
	bundle := canvasbundle.NewWriter(w, snap.title)
	names := make([]string, 0, len(snap.json)+len(snap.files))
	for name := range snap.json {
		names = append(names, name)
	}
	for name := range snap.files {
		if _, ok := snap.json[name]; !ok {
			names = append(names, name)
		}
	}
	sort.Strings(names)
	for _, name := range names {
		if err := ctx.Err(); err != nil {
			return "", err
		}
		if data, ok := snap.json[name]; ok {
			if err = bundle.Add(name, bytes.NewReader(data)); err != nil {
				return "", err
			}
			continue
		}
		f, err := snap.files[name]()
		if err != nil {
			return "", err
		}
		err = bundle.Add(name, f)
		f.Close()
		if err != nil {
			return "", err
		}
	}
	return snap.title, bundle.Finish()
}
