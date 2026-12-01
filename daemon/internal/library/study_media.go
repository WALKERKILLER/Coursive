package library

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"path"
	"path/filepath"
	"strings"
)

type StudyMediaClip struct {
	Text         string `json:"text"`
	ImagePath    string `json:"image_path,omitempty"`
	Fingerprint  string `json:"fingerprint"`
	Availability string `json:"availability"`
}

// Only a saved, explicit video object (or its lecture's indexed local video) may be processed.
func (l *Library) studyMediaFile(ctx context.Context, lecture, object string) (*os.File, error) {
	canvas := lecture
	if !strings.HasPrefix(canvas, "nb:") && !strings.HasPrefix(canvas, "lec:") {
		canvas = "lec:" + canvas
	}
	d, e := l.CanvasDocument(ctx, canvas, nil)
	if e != nil {
		return nil, e
	}
	for _, o := range d.Objects {
		if o.ID != object {
			continue
		}
		if o.Type == "video" {
			if o.Path == "" && o.OriginalPath != "" {
				if raw, ok := strings.CutPrefix(canvas, "lec:"); ok {
					return l.StudyCourseSource(ctx, raw, o.OriginalPath)
				}
				handle, err := l.resolveCanvas(ctx, canvas)
				if err != nil {
					return nil, err
				}
				defer handle.Root.Close()
				items, err := l.packCatalog(ctx, handle.PackIDs)
				if err != nil {
					return nil, err
				}
				for _, item := range items {
					if item.Path != o.OriginalPath {
						continue
					}
					if err := checkedStudyDir(handle.Root, path.Dir(item.Path), false); err != nil {
						return nil, err
					}
					st, err := handle.Root.Lstat(item.Path)
					if err != nil || !st.Mode().IsRegular() {
						return nil, ErrStudyInvalid
					}
					return handle.Root.Open(item.Path)
				}
				return nil, ErrStudyInvalid
			}
			return l.CanvasSource(ctx, canvas, o.Path)
		}
		if raw, ok := strings.CutPrefix(canvas, "lec:"); o.Type == "lecture" && ok {
			assets, e := l.Store.Assets(ctx, raw)
			if e != nil {
				return nil, e
			}
			for _, a := range assets {
				if a.Kind == "video" {
					return l.StudySource(ctx, raw, a.Path)
				}
			}
		}
	}
	return nil, fmt.Errorf("%w：此视频没有可读取的本地文件，请先下载；不会上传完整视频", ErrStudyInvalid)
}
func (l *Library) studyClipKey(ctx context.Context, lecture, object string, from, to int64) (*os.File, string, error) {
	if from < 0 || to <= from || to-from > 180000 || to > 7*24*3600*1000 {
		return nil, "", ErrStudyInvalid
	}
	f, e := l.studyMediaFile(ctx, lecture, object)
	if e != nil {
		return nil, "", e
	}
	st, e := f.Stat()
	if e != nil {
		f.Close()
		return nil, "", e
	}
	key := studyHash(fmt.Sprintf("%s|%s|%d|%d|%d|%d", strings.TrimPrefix(lecture, "lec:"), object, st.Size(), st.ModTime().UnixNano(), from, to))
	return f, key, nil
}
func (l *Library) CachedStudyClip(ctx context.Context, lecture, object string, from, to int64) (StudyMediaClip, bool) {
	var out StudyMediaClip
	f, key, e := l.studyClipKey(ctx, lecture, object, from, to)
	if e != nil {
		return out, false
	}
	f.Close()
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
	r, dir, e := l.mediaCacheRoot(ctx, lecture)
	if e != nil {
		return out, false
	}
	defer r.Close()
	b, e := r.ReadFile(dir + "/.study-cache/" + key + ".json")
	if e != nil || len(b) > 100000 {
		return out, false
	}
	e = json.Unmarshal(b, &out)
	return out, e == nil
}
func (l *Library) PrepareStudyClip(ctx context.Context, lecture, object string, from, to int64, render func(context.Context, *os.File, string) (StudyMediaClip, error)) (StudyMediaClip, error) {
	var out StudyMediaClip
	f, key, e := l.studyClipKey(ctx, lecture, object, from, to)
	if e != nil {
		return out, e
	}
	defer f.Close()
	temp, e := os.MkdirTemp("", "coursive-study-clip-")
	if e != nil {
		return out, e
	}
	defer os.RemoveAll(temp)
	out, e = render(ctx, f, temp)
	if e != nil {
		return out, e
	}
	if len(out.Text) > 80000 {
		return out, ErrStudyLimit
	}
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
	r, dir, e := l.mediaCacheRoot(ctx, lecture)
	if e != nil {
		return out, e
	}
	defer r.Close()
	dir += "/.study-cache"
	if e = checkedStudyDir(r, dir, true); e != nil {
		return out, e
	}
	if out.ImagePath != "" {
		b, e := os.ReadFile(filepath.Join(temp, "frame.png"))
		if e != nil {
			return out, e
		}
		if len(b) > 3<<20 {
			return out, ErrStudyLimit
		}
		out.ImagePath = dir + "/" + key + ".png"
		if e = writeStudyBytes(r, out.ImagePath, b); e != nil {
			return out, e
		}
	}
	out.Fingerprint = studyHash(out.Text + key)
	b, e := json.Marshal(out)
	if e != nil {
		return out, e
	}
	e = writeStudyBytes(r, dir+"/"+key+".json", b)
	return out, e
}

func (l *Library) mediaCacheRoot(ctx context.Context, id string) (*os.Root, string, error) {
	if strings.HasPrefix(id, "lec:") || strings.HasPrefix(id, "nb:") {
		return l.canvasRoot(ctx, id)
	}
	return l.studyRoot(ctx, id)
}
