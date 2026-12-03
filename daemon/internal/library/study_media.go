package library

import (
	"context"
	"encoding/json"
	"errors"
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

// A lecture may reference its legacy course directory or an explicitly mounted
// pack. Saving the reference and opening the stream use the same ownership check.
func (l *Library) openOriginalVideo(ctx context.Context, h CanvasHandle, card StudyObject) (*os.File, error) {
	if h.LectureID != "" {
		f, err := l.StudyCourseSource(ctx, h.LectureID, card.OriginalPath)
		if err == nil || !errors.Is(err, ErrStudyInvalid) {
			return f, err
		}
	}
	check := l.canvasSourceCheck(ctx, h)
	if err := check(card.OriginalPath, card.SourceLectureID); err != nil {
		return nil, err
	}
	return h.Root.Open(card.OriginalPath)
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
		if o.Type != "video" {
			break
		}
		if o.Path != "" {
			return l.CanvasSource(ctx, canvas, o.Path)
		}
		h, err := l.resolveCanvas(ctx, canvas)
		if err != nil {
			return nil, err
		}
		defer h.Root.Close()
		if o.courseStream() {
			if err := l.canvasSourceCheck(ctx, h)("", o.SourceLectureID); err != nil {
				return nil, err
			}
			assets, err := l.Store.Assets(ctx, o.SourceLectureID)
			if err != nil {
				return nil, err
			}
			for _, asset := range assets {
				if asset.Kind == "video" {
					return l.StudySource(ctx, o.SourceLectureID, asset.Path)
				}
			}
			break
		}
		return l.openOriginalVideo(ctx, h, o)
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
	return l.readClipCacheLocked(ctx, lecture, key)
}

func (l *Library) readClipCacheLocked(ctx context.Context, lecture, key string) (StudyMediaClip, bool) {
	var out StudyMediaClip
	r, dir, e := l.mediaCacheRoot(ctx, lecture)
	if e != nil {
		return out, false
	}
	defer r.Close()
	for _, sub := range []string{"/.coursive/media/", "/.study-cache/"} {
		rel := dir + sub + key + ".json"
		if err := checkedStudyDir(r, path.Dir(rel), false); errors.Is(err, os.ErrNotExist) {
			continue
		} else if err != nil {
			return out, false
		}
		if err := readCanvasJSON(r, rel, &out); errors.Is(err, os.ErrNotExist) {
			continue
		} else if err != nil {
			return out, false
		}
		if out.ImagePath != "" {
			if out.ImagePath != dir+sub+key+".png" {
				return StudyMediaClip{}, false
			}
			if st, err := r.Lstat(out.ImagePath); err != nil || !st.Mode().IsRegular() {
				out.ImagePath = ""
			}
		}
		return out, true
	}
	return out, false
}
func (l *Library) PrepareStudyClip(ctx context.Context, lecture, object string, from, to int64, frame, transcript bool, render func(context.Context, *os.File, string) (StudyMediaClip, error)) (StudyMediaClip, error) {
	var out StudyMediaClip
	f, key, e := l.studyClipKey(ctx, lecture, object, from, to)
	if e != nil {
		return out, e
	}
	defer f.Close()
	l.studyMu.Lock()
	cached, ok := l.readClipCacheLocked(ctx, lecture, key)
	l.studyMu.Unlock()
	if ok && (!frame || cached.ImagePath != "") && (!transcript || cached.Text != "") {
		return cached, nil
	}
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
	dir += "/.coursive/media"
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
	// Two independent frame and transcript requests may finish in either order.
	if previous, ok := l.readClipCacheLocked(ctx, lecture, key); ok {
		if out.Text == "" && previous.Text != "" {
			out.Text = previous.Text
			out.Availability = previous.Availability
		}
		if out.ImagePath == "" {
			out.ImagePath = previous.ImagePath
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
