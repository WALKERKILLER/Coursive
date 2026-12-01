package library

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"io/fs"
	"os"
	"path"
	"slices"
	"sort"
	"strings"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/portable"
)

// The archive names are independent of the source canvas' physical directory.
type bundleSnapshot struct {
	title string
	json  map[string][]byte
	files map[string]string
}

func bundleJSON(v any) ([]byte, error) { return json.Marshal(v) }
func isVideoFile(rel string) bool {
	return slices.Contains([]string{".mp4", ".mov", ".m4v", ".mkv", ".webm", ".avi", ".ts"}, strings.ToLower(path.Ext(rel)))
}
func visitBundleStrings(v any, field string, rewrite func(string, string) (string, error)) (any, error) {
	switch a := v.(type) {
	case string:
		return rewrite(field, a)
	case map[string]any:
		for k, value := range a {
			next, err := visitBundleStrings(value, k, rewrite)
			if err != nil {
				return nil, err
			}
			a[k] = next
		}
		// Media-omitted snapshots inside a pending fork or an inverse patch need
		// the same stable placeholder as a video card in the main document.
		if a["type"] == "video" && a["layer"] != nil && (a["path"] == nil || a["path"] == "") && (a["original_path"] == nil || a["original_path"] == "") {
			a["type"] = "text"
			a["generation"] = "offline-video"
			if a["text"] == nil {
				a["text"] = a["title"]
			}
		}
	case []any:
		for i, value := range a {
			next, err := visitBundleStrings(value, field, rewrite)
			if err != nil {
				return nil, err
			}
			a[i] = next
		}
	}
	return v, nil
}
func remapBundleJSON(raw []byte, rewrite func(string, string) (string, error)) ([]byte, error) {
	var v any
	decoder := json.NewDecoder(bytes.NewReader(raw))
	decoder.UseNumber()
	if err := decoder.Decode(&v); err != nil {
		return nil, err
	}
	if decoder.Decode(new(any)) != io.EOF {
		return nil, ErrStudyInvalid
	}
	out, err := visitBundleStrings(v, "", rewrite)
	if err != nil {
		return nil, err
	}
	return json.Marshal(out)
}
func domainPath(field string) bool {
	return slices.Contains([]string{"path", "source", "original_path", "document_id", "resource", "fork_snapshot", "workspace_id", "canvas_id", "source_canvas_id", "source_lecture_id"}, field)
}
func localAbsolute(v string) bool {
	return strings.HasPrefix(v, "/") || strings.HasPrefix(v, "~"+"/") || strings.HasPrefix(v, "file:") || strings.Contains(v, "\\") || len(v) > 2 && v[1] == ':' && v[2] == '/'
}
func walkBundleFiles(h CanvasHandle, rel string, visit func(string, fs.DirEntry) error) error {
	if err := checkedStudyDir(h.Root, rel, false); err != nil {
		if os.IsNotExist(err) {
			return nil
		}
		return err
	}
	return fs.WalkDir(h.Root.FS(), rel, func(file string, entry fs.DirEntry, e error) error {
		if e != nil {
			return e
		}
		if entry.Type()&fs.ModeSymlink != 0 {
			return ErrStudyInvalid
		}
		if strings.HasPrefix(entry.Name(), ".") {
			if entry.IsDir() {
				return fs.SkipDir
			}
			return nil
		}
		if entry.IsDir() {
			return nil
		}
		info, err := entry.Info()
		if err != nil {
			return err
		}
		if !info.Mode().IsRegular() {
			return ErrStudyInvalid
		}
		return visit(file, entry)
	})
}

func (l *Library) snapshotBundle(ctx context.Context, h CanvasHandle, withMedia bool) (bundleSnapshot, error) {
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
	out := bundleSnapshot{title: h.meta.Title, json: map[string][]byte{}, files: map[string]string{}}
	if err := recoverCanvasTransaction(h); err != nil {
		return out, err
	}
	doc, err := readStudy(h.Root, h.Dir+"/study-canvas.json")
	if err != nil {
		return out, err
	}
	memory, err := readMemory(h)
	if err != nil {
		return out, err
	}
	projectMemory(&memory, doc)
	prefix := h.Dir + "/study-assets/"
	for i := range doc.Objects {
		c := &doc.Objects[i]
		if err := l.snapshotCardNote(ctx, h, c); err != nil {
			return out, err
		}
		if c.Type == "lecture" && withMedia && h.LectureID != "" {
			assets, e := l.Store.Assets(ctx, h.LectureID)
			if e != nil {
				return out, e
			}
			for _, a := range assets {
				if a.Kind != "video" {
					continue
				}
				f, e := openStudySource(h.Root, h.Dir, a.Path)
				if os.IsNotExist(e) {
					continue
				}
				if e != nil {
					return out, e
				}
				f.Close()
				member := "assets/media/" + studyHash(a.Path)[:16] + path.Ext(a.Path)
				out.files[member] = a.Path
				c.Type = "video"
				c.Path = member
				break
			}
		}
		if c.Type == "video" && withMedia && c.Path == "" && c.OriginalPath != "" {
			if err := l.validateCanvasProvenance(ctx, h, StudyDocument{Objects: []StudyObject{*c}}); err != nil {
				return out, err
			}
			member := "assets/media/" + studyHash(c.OriginalPath)[:16] + path.Ext(c.OriginalPath)
			out.files[member] = c.OriginalPath
			c.Path = member
		}
		if c.Type == "lecture" || c.Type == "video" && (!withMedia || c.Path == "") {
			c.Type = "text"
			c.Generation = "offline-video"
			c.Path = ""
			c.Source = ""
			if c.Text == "" {
				c.Text = c.Title
			}
		}
		c.OriginalPath = ""
		c.SourceLectureID = ""
	}
	rewrite := func(field, s string) (string, error) {
		if domainPath(field) && localAbsolute(s) {
			return "", ErrStudyInvalid
		}
		if tail, ok := strings.CutPrefix(s, prefix); ok && domainPath(field) {
			if isVideoFile(tail) && !withMedia {
				return "", nil
			}
			return "assets/" + tail, nil
		}
		if (field == "workspace_id" || field == "canvas_id") && (s == h.CanonicalID || s == h.LectureID && s != "") {
			return "bundle:self", nil
		}
		if field == "original_path" || field == "source_lecture_id" {
			return "", nil
		}
		return s, nil
	}
	addJSON := func(name string, raw []byte) error {
		b, err := remapBundleJSON(raw, rewrite)
		if err == nil {
			out.json[name] = b
		}
		return err
	}
	raw, err := storedStudyBytes(doc)
	if err != nil {
		return out, err
	}
	if err = addJSON("document.json", raw); err != nil {
		return out, err
	}
	raw, err = bundleJSON(memory)
	if err != nil {
		return out, err
	}
	if err = addJSON("memory.json", raw); err != nil {
		return out, err
	}
	for _, dir := range []string{"study-assets", "study-commits", "study-drafts", "study-conversations"} {
		folder := h.Dir + "/" + dir
		if err = walkBundleFiles(h, folder, func(file string, entry fs.DirEntry) error {
			rel := strings.TrimPrefix(file, folder+"/")
			if strings.HasSuffix(rel, ".tmp") || strings.Contains(rel, ".pre-v") || !withMedia && isVideoFile(rel) {
				return nil
			}
			member := strings.TrimPrefix(dir, "study-") + "/" + rel
			if dir == "study-assets" && !((strings.HasPrefix(rel, "attachments/") || strings.HasPrefix(rel, "fork-snapshots/") && path.Base(rel) == "snapshot.json") && path.Ext(rel) == ".json") {
				out.files[member] = file
				return nil
			}
			if path.Ext(rel) != ".json" {
				return ErrStudyInvalid
			}
			info, err := entry.Info()
			if err != nil {
				return err
			}
			if info.Size() > StudyDocumentLimit {
				return ErrStudyLimit
			}
			raw, err := h.Root.ReadFile(file)
			if err != nil {
				return err
			}
			if dir == "study-drafts" {
				var draft CanvasDraft
				if json.Unmarshal(raw, &draft) != nil {
					return ErrStudyInvalid
				}
				for i := range draft.Operations {
					op := &draft.Operations[i]
					if op.Kind == "fork_card" && op.Status == "pending" && op.ForkSnapshot == "" {
						if err := l.captureBundleFork(ctx, &out, op, withMedia); err != nil {
							return err
						}
					}
				}
				raw, err = json.Marshal(draft)
				if err != nil {
					return err
				}
			}
			return addJSON(member, raw)
		}); err != nil {
			return out, err
		}
	}
	return out, nil
}

func (l *Library) ExportCanvasBundle(ctx context.Context, id string, withMedia bool, w io.Writer) error {
	h, err := l.resolveCanvas(ctx, id)
	if err != nil {
		return err
	}
	defer h.Root.Close()
	snap, err := l.snapshotBundle(ctx, h, withMedia)
	if err != nil {
		return err
	}
	bundle := portable.NewCanvasBundle(w, snap.title)
	names := make([]string, 0, len(snap.json)+len(snap.files))
	for name := range snap.json {
		names = append(names, name)
	}
	for name := range snap.files {
		names = append(names, name)
	}
	sort.Strings(names)
	for _, name := range names {
		if err := ctx.Err(); err != nil {
			return err
		}
		if data, ok := snap.json[name]; ok {
			if err = bundle.Add(name, bytes.NewReader(data)); err != nil {
				return err
			}
			continue
		}
		file := snap.files[name]
		if err = checkedStudyDir(h.Root, path.Dir(file), false); err != nil {
			return err
		}
		st, err := h.Root.Lstat(file)
		if err != nil {
			return err
		}
		if !st.Mode().IsRegular() {
			return ErrStudyInvalid
		}
		f, err := h.Root.Open(file)
		if err != nil {
			return err
		}
		err = bundle.Add(name, f)
		f.Close()
		if err != nil {
			return err
		}
	}
	return bundle.Finish()
}

func (l *Library) ImportCanvasBundle(ctx context.Context, r io.ReaderAt, size int64) (CanvasSummary, error) {
	var out CanvasSummary
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return out, err
	}
	defer root.Close()
	id := studyID()
	final := "notebooks/" + id
	stage := "notebooks/.bundle-" + id
	if err = root.Mkdir("notebooks", 0700); err != nil && !os.IsExist(err) {
		return out, err
	}
	parent, err := root.Lstat("notebooks")
	if err != nil {
		return out, err
	}
	if !parent.IsDir() || parent.Mode()&os.ModeSymlink != 0 {
		return out, ErrStudyInvalid
	}
	if err = root.Mkdir(stage, 0700); err != nil {
		return out, err
	}
	defer root.RemoveAll(stage)
	staging, err := root.OpenRoot(stage)
	if err != nil {
		return out, err
	}
	defer staging.Close()
	manifest, err := portable.ExtractCanvasBundle(staging, r, size)
	if err != nil {
		return out, errors.Join(ErrStudyInvalid, err)
	}
	now := time.Now().Unix()
	n := Notebook{ID: id, Title: manifest.Title, PackIDs: []string{}, SchemaVersion: 2, CreatedAt: now, UpdatedAt: now, LastOpenedAt: now}
	h := CanvasHandle{CanonicalID: "nb:" + id, Kind: "notebook", Root: root, Dir: stage, PackIDs: n.PackIDs, meta: n}
	rewrite := func(folder, field, s string) (string, error) {
		if domainPath(field) && localAbsolute(s) {
			return "", ErrStudyInvalid
		}
		if s == "bundle:self" && (field == "workspace_id" || field == "canvas_id") {
			return h.CanonicalID, nil
		}
		if domainPath(field) && strings.HasPrefix(s, "assets/") {
			if manifest.Files[s] == "" {
				return "", ErrStudyInvalid
			}
			return folder + "/study-assets/" + strings.TrimPrefix(s, "assets/"), nil
		}
		if (field == "original_path" || field == "source_lecture_id") && s != "" {
			return "", ErrStudyInvalid
		}
		return s, nil
	}
	read := func(name, folder string, limit int64) ([]byte, error) {
		st, err := staging.Lstat(name)
		if err != nil {
			return nil, err
		}
		if !st.Mode().IsRegular() || st.Size() > limit {
			return nil, ErrStudyLimit
		}
		raw, err := staging.ReadFile(name)
		if err != nil {
			return nil, err
		}
		return remapBundleJSON(raw, func(f, s string) (string, error) { return rewrite(folder, f, s) })
	}
	raw, err := read("document.json", stage, StudyDocumentLimit)
	if err != nil {
		return out, err
	}
	var d StudyDocument
	if json.Unmarshal(raw, &d) != nil {
		return out, ErrStudyInvalid
	}
	raw, err = read("memory.json", final, 4<<20)
	if err != nil {
		return out, err
	}
	var m StudyMemory
	if json.Unmarshal(raw, &m) != nil {
		return out, ErrStudyInvalid
	}
	m.CanvasID = h.CanonicalID
	if err = validateMemory(m, d, h.CanonicalID); err != nil {
		return out, err
	}
	for name := range manifest.Files {
		if err := ctx.Err(); err != nil {
			return out, err
		}
		dir, rel, _ := strings.Cut(name, "/")
		switch dir {
		case "document.json", "memory.json":
			continue
		case "assets":
			if (strings.HasPrefix(rel, "attachments/") && strings.HasSuffix(rel, ".json")) || (strings.HasPrefix(rel, "fork-snapshots/") && path.Base(rel) == "snapshot.json") {
				limit := int64(StudyAttachmentLimit)
				if strings.HasPrefix(rel, "fork-snapshots/") {
					limit = StudyDocumentLimit
				}
				b, err := read(name, final, limit)
				if err != nil {
					return out, err
				}
				if err = writeStudyBytes(root, stage+"/"+name, b); err != nil {
					return out, err
				}
			}
			continue
		case "commits", "drafts", "conversations":
			if strings.Contains(rel, "/") || !validStudyID(strings.TrimSuffix(rel, ".json")) {
				return out, ErrStudyInvalid
			}
			b, err := read(name, final, StudyDocumentLimit)
			if err != nil {
				return out, err
			}
			localID := strings.TrimSuffix(rel, ".json")
			switch dir {
			case "drafts":
				var draft CanvasDraft
				if json.Unmarshal(b, &draft) != nil || draft.ID != localID || !notebookID.MatchString(localID) || draft.SchemaVersion != 1 {
					return out, ErrStudyInvalid
				}
				draft.BaseRevision = d.Revision
				draft.CanvasID = h.CanonicalID
				if err = validateDraft(draft, d); err != nil {
					return out, err
				}
				for _, op := range draft.Operations {
					if !slices.Contains([]string{"pending", "rejected", "accepted"}, op.Status) {
						return out, ErrStudyInvalid
					}
				}
				b, err = json.Marshal(draft)
				if err != nil {
					return out, err
				}
			case "commits":
				var c CanvasCommit
				if json.Unmarshal(b, &c) != nil || c.ID != localID || !notebookID.MatchString(localID) || c.CanvasID != h.CanonicalID {
					return out, ErrStudyInvalid
				}
			case "conversations":
				var c StudyConversation
				if json.Unmarshal(b, &c) != nil || c.ID != localID {
					return out, ErrStudyInvalid
				}
			}
			target := stage + "/study-" + dir
			if err = checkedStudyDir(root, target, true); err != nil {
				return out, err
			}
			if err = writeStudyBytes(root, target+"/"+rel, b); err != nil {
				return out, err
			}
		default:
			return out, ErrStudyInvalid
		}
	}
	if _, ok := manifest.Files["document.json"]; !ok {
		return out, ErrStudyInvalid
	}
	if _, err = staging.Lstat("assets"); err == nil {
		if err = staging.Rename("assets", "study-assets"); err != nil {
			return out, err
		}
	} else if !os.IsNotExist(err) {
		return out, err
	}
	if err = validateStudy(d, root, stage, true); err != nil {
		return out, err
	}
	if err = l.validateCanvasProvenance(ctx, h, d); err != nil {
		return out, err
	}
	raw, err = read("document.json", final, StudyDocumentLimit)
	if err != nil {
		return out, err
	}
	if err = writeStudyBytes(root, stage+"/study-canvas.json", raw); err != nil {
		return out, err
	}
	if err = writeMemory(h, m); err != nil {
		return out, err
	}
	raw, err = json.Marshal(n)
	if err != nil {
		return out, err
	}
	if err = writeStudyBytes(root, stage+"/notebook.json", raw); err != nil {
		return out, err
	}
	for _, name := range []string{"document.json", "memory.json", "commits", "drafts", "conversations"} {
		if err = staging.RemoveAll(name); err != nil {
			return out, err
		}
	}
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
	if _, err = root.Lstat(final); !os.IsNotExist(err) {
		if err == nil {
			err = ErrStudyConflict
		}
		return out, err
	}
	if err = root.Rename(stage, final); err != nil {
		return out, err
	}
	h.Dir = final
	l.refreshCanvasIndex(ctx, h, nil)
	return h.summary()
}
