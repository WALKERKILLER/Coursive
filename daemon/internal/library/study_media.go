package library

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"slices"
	"strings"

	"github.com/walkerkiller/coursive/daemon/internal/store"
)

type StudyMediaClip struct {
	Text         string `json:"text"`
	ImagePath    string `json:"image_path,omitempty"`
	Fingerprint  string `json:"fingerprint"`
	Availability string `json:"availability"`
}

// Use a course transcript only for a mounted stream or its indexed original
// video. A local clip can contribute its own frame and transcribed audio.
func (l *Library) recordingContext(ctx context.Context, canvas string, card StudyObject, at int64, span []int64, anchor *StudyAnchor) (StudyMediaClip, error) {
	from, to := max(0, at-45000), at+15000
	if span != nil {
		if len(span) != 2 {
			return StudyMediaClip{}, ErrStudyInvalid
		}
		from, to = span[0], span[1]
	}
	if from < 0 || to <= from || to-from > 180000 || to > 7*24*3600*1000 {
		return StudyMediaClip{}, ErrStudyInvalid
	}
	anchor.TimeStartMs, anchor.TimeEndMs = from, to
	clip, cached := l.CachedStudyClip(ctx, canvas, card.ID, from, to)
	if !cached {
		clip.Availability = "transcript_missing; selected local clip can be transcribed on demand"
		clip.Fingerprint = studyHash("")
	}
	anchor.Fingerprint = clip.Fingerprint
	if card.SourceLectureID == "" || card.Path != "" {
		return clip, nil
	}
	h, err := l.resolveCanvas(ctx, canvas)
	if err != nil {
		return StudyMediaClip{}, err
	}
	defer h.Root.Close()
	if err := l.canvasSourceCheck(ctx, h)("", card.SourceLectureID); err != nil {
		return StudyMediaClip{}, err
	}
	if card.OriginalPath != "" {
		assets, err := l.Store.Assets(ctx, card.SourceLectureID)
		if err != nil {
			return StudyMediaClip{}, err
		}
		if !slices.ContainsFunc(assets, func(a store.Asset) bool {
			return a.Kind == "video" && a.Path == card.OriginalPath
		}) {
			return clip, nil
		}
	}
	segments, err := l.Store.Segments(ctx, card.SourceLectureID, from, to)
	if err != nil {
		return StudyMediaClip{}, err
	}
	var transcript strings.Builder
	for _, s := range segments {
		line := fmt.Sprintf("[%d–%d ms] %s\n", s.StartMs, s.EndMs, s.Text)
		if transcript.Len()+len(line) > 24000 {
			break
		}
		transcript.WriteString(line)
	}
	if transcript.Len() > 0 {
		clip.Text = transcript.String()
		clip.Availability = "timestamped_transcript"
		clip.Fingerprint = studyHash(clip.Text)
		anchor.Fingerprint = clip.Fingerprint
	}
	return clip, nil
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

// Find a downloaded recording in the mounted lecture. A download removed on
// this device can still have an index entry ahead of a usable second angle.
func (l *Library) openIndexedRecording(ctx context.Context, h CanvasHandle, lecture string) (*os.File, string, error) {
	if err := l.canvasSourceCheck(ctx, h)("", lecture); err != nil {
		return nil, "", err
	}
	root, dir, err := l.canvasRoot(ctx, "lec:"+lecture)
	if err != nil {
		return nil, "", err
	}
	defer root.Close()
	assets, err := l.Store.Assets(ctx, lecture)
	if err != nil {
		return nil, "", err
	}
	for _, a := range assets {
		if a.Kind != "video" {
			continue
		}
		f, err := openStudySource(root, dir, a.Path)
		if !errors.Is(err, os.ErrNotExist) {
			return f, a.Path, err
		}
	}
	return nil, "", os.ErrNotExist
}

// Only a saved, explicit video object (or its lecture's indexed local video) may be processed.
func (l *Library) CanvasVideoSource(ctx context.Context, canvas, object string) (*os.File, error) {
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
			f, _, err := l.openIndexedRecording(ctx, h, o.SourceLectureID)
			if !errors.Is(err, os.ErrNotExist) {
				return f, err
			}
			break
		}
		return l.openOriginalVideo(ctx, h, o)
	}
	return nil, fmt.Errorf("%w：此视频没有可读取的本地文件，请先下载；不会上传完整视频", ErrStudyInvalid)
}
func (l *Library) studyClipKey(ctx context.Context, canvas, object string, from, to int64) (*os.File, string, error) {
	if from < 0 || to <= from || to-from > 180000 || to > 7*24*3600*1000 {
		return nil, "", ErrStudyInvalid
	}
	f, e := l.CanvasVideoSource(ctx, canvas, object)
	if e != nil {
		return nil, "", e
	}
	st, e := f.Stat()
	if e != nil {
		f.Close()
		return nil, "", e
	}
	key := studyHash(fmt.Sprintf("%s|%s|%d|%d|%d|%d", strings.TrimPrefix(canvas, "lec:"), object, st.Size(), st.ModTime().UnixNano(), from, to))
	return f, key, nil
}
func (l *Library) CachedStudyClip(ctx context.Context, canvas, object string, from, to int64) (StudyMediaClip, bool) {
	var out StudyMediaClip
	f, key, e := l.studyClipKey(ctx, canvas, object, from, to)
	if e != nil {
		return out, false
	}
	f.Close()
	l.studyMu.Lock()
	defer l.studyMu.Unlock()
	return l.readClipCacheLocked(ctx, canvas, key)
}

func (l *Library) readClipCacheLocked(ctx context.Context, canvas, key string) (StudyMediaClip, bool) {
	var out StudyMediaClip
	r, dir, e := l.canvasRoot(ctx, canvas)
	if e != nil {
		return out, false
	}
	defer r.Close()
	dir += "/.coursive/media"
	if err := checkedStudyDir(r, dir, false); err != nil {
		return out, false
	}
	if err := readCanvasJSON(r, dir+"/"+key+".json", &out); err != nil {
		return out, false
	}
	if out.ImagePath != "" {
		if out.ImagePath != dir+"/"+key+".png" {
			return StudyMediaClip{}, false
		}
		if st, err := r.Lstat(out.ImagePath); err != nil || !st.Mode().IsRegular() {
			out.ImagePath = ""
		}
	}
	return out, true
}
func (l *Library) PrepareStudyClip(ctx context.Context, canvas, object string, from, to int64, frame, transcript bool, render func(context.Context, *os.File, string) (StudyMediaClip, error)) (StudyMediaClip, error) {
	var out StudyMediaClip
	f, key, e := l.studyClipKey(ctx, canvas, object, from, to)
	if e != nil {
		return out, e
	}
	defer f.Close()
	l.studyMu.Lock()
	cached, ok := l.readClipCacheLocked(ctx, canvas, key)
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
	r, dir, e := l.canvasRoot(ctx, canvas)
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
	if previous, ok := l.readClipCacheLocked(ctx, canvas, key); ok {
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
