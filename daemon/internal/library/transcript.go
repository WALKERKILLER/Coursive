package library

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"unicode/utf8"

	"github.com/walkerkiller/coursive/daemon/internal/store"
)

// SaveTranscript writes transcript.srt and transcript.md and indexes segments.
func (l *Library) SaveTranscript(ctx context.Context, lectureID string, segs []store.Segment, engine string) error {
	l.mirrorMu.Lock()
	defer l.mirrorMu.Unlock()
	c, lec, dir, err := l.ensureLectureLocked(ctx, lectureID)
	if err != nil {
		return err
	}
	srt, md := renderTranscript(c, lec, segs, engine)
	var duration int64
	if len(segs) > 0 {
		duration = segs[len(segs)-1].EndMs / 1000
	}
	meta, err := json.Marshal(map[string]any{"engine": engine, "segments": len(segs), "duration_seconds": duration})
	if err != nil {
		return err
	}
	asset := store.Asset{
		LectureID: lectureID, Kind: "transcript", Path: dir + "/transcript.srt",
		Bytes: int64(len(srt)), Meta: meta,
	}
	_, err = l.applyTranscript(ctx, lectureID, segs, &asset, []transcriptFile{
		{path: asset.Path, data: srt},
		{path: dir + "/transcript.md", data: md},
	})
	return err
}

func renderTranscript(c store.Course, lec store.Lecture, segs []store.Segment, engine string) ([]byte, []byte) {
	var srt, md strings.Builder
	for i, g := range segs {
		fmt.Fprintf(&srt, "%d\n%s --> %s\n%s\n\n", i+1, fmtSRT(g.StartMs), fmtSRT(g.EndMs), strings.TrimSpace(g.Text))
	}
	fmt.Fprintf(&md, "---\nschema: coursive/transcript@1\ncourse: %q\nlecture: %q\nlecture_id: %q\ndate: %q\nengine: %s\nsegments: %d\n---\n\n",
		c.Title, lec.Title, lec.ID, lec.Date, engine, len(segs))
	fmt.Fprintf(&md, "# %s · %s 转写稿\n\n", c.Title, lec.Title)
	md.WriteString("> 每段以 `[mm:ss]` 开头，表示该段在录像中的起始时间。\n\n")
	// Group utterances into ~60s paragraphs for readability.
	var para []string
	var paraStart int64 = -1
	flush := func() {
		if len(para) > 0 {
			fmt.Fprintf(&md, "[%s] %s\n\n", fmtClock(paraStart), strings.Join(para, ""))
		}
		para, paraStart = nil, -1
	}
	for _, g := range segs {
		if paraStart < 0 {
			paraStart = g.StartMs
		}
		para = append(para, strings.TrimSpace(g.Text)+punct(g.Text))
		if g.EndMs-paraStart >= 60000 {
			flush()
		}
	}
	flush()
	return []byte(srt.String()), []byte(md.String())
}

func (l *Library) removeTranscript(ctx context.Context, lectureID string) (int64, error) {
	l.mirrorMu.Lock()
	defer l.mirrorMu.Unlock()
	lec, err := l.Store.Lecture(ctx, lectureID)
	if err != nil {
		return 0, err
	}
	assets, err := l.Store.Assets(ctx, lectureID)
	if err != nil {
		return 0, err
	}
	var files []transcriptFile
	seen := map[string]bool{}
	add := func(rel string) {
		if !seen[rel] {
			files = append(files, transcriptFile{path: rel})
			seen[rel] = true
		}
	}
	if lec.Dir != "" {
		add(lec.Dir + "/transcript.srt")
		add(lec.Dir + "/transcript.md")
	}
	for _, asset := range assets {
		if asset.Kind == "transcript" {
			if !strings.HasPrefix(asset.Path, lec.Dir+"/") || path.Clean(asset.Path) != asset.Path || strings.ContainsRune(asset.Path, '\\') {
				return 0, fmt.Errorf("transcript asset is outside its lecture: %q", asset.Path)
			}
			add(asset.Path)
		}
	}
	return l.applyTranscript(ctx, lectureID, nil, nil, files)
}

type transcriptFile struct {
	path string
	data []byte // nil deletes a file
}

// applyTranscript publishes the files and the index under mirrorMu.
func (l *Library) applyTranscript(ctx context.Context, lectureID string, segs []store.Segment, asset *store.Asset, files []transcriptFile) (int64, error) {
	if err := l.recoverMirrors(ctx); err != nil {
		return 0, err
	}
	if len(files) == 0 {
		return 0, l.Store.ReplaceTranscript(ctx, "", lectureID, segs, asset, nil)
	}
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return 0, err
	}
	defer root.Close()
	var freed int64
	m := l.beginMirror()
	err = l.Store.ReplaceTranscript(ctx, m.token(), lectureID, segs, asset, func() error {
		for _, f := range files {
			if err := checkedStudyDir(root, path.Dir(f.path), false); err != nil &&
				!(f.data == nil && errors.Is(err, os.ErrNotExist)) {
				return err
			}
			before, err := mirrorFileBytes(root, f.path)
			if err != nil {
				return err
			}
			if err := m.replaceRooted(root, f.path, before, f.data); err != nil {
				return err
			}
			if f.data == nil {
				freed += int64(len(before))
			}
		}
		return nil
	})
	m.finish(ctx, err)
	if err != nil {
		return 0, err
	}
	return freed, l.writeLectureJSONLocked(ctx, lectureID)
}

func punct(s string) string {
	s = strings.TrimSpace(s)
	if s == "" {
		return ""
	}
	r, _ := utf8.DecodeLastRuneInString(s)
	if strings.ContainsRune("。！？，、；：.!?,", r) {
		return ""
	}
	return "，"
}

func fmtSRT(ms int64) string {
	return fmt.Sprintf("%02d:%02d:%02d,%03d", ms/3600000, ms%3600000/60000, ms%60000/1000, ms%1000)
}

var srtTime = regexp.MustCompile(`(\d+):(\d+):(\d+)[,.](\d+)\s*-->\s*(\d+):(\d+):(\d+)[,.](\d+)`)

// srtMs reads one SRT clock. Fields are decimal even with a leading zero
// ("08" is eight); the fraction is in milliseconds whatever its width.
func srtMs(h, mi, se, frac string) int64 {
	n := func(s string) int64 {
		v, _ := strconv.ParseInt(s, 10, 64)
		return v
	}
	frac = (frac + "000")[:3]
	return n(h)*3600000 + n(mi)*60000 + n(se)*1000 + n(frac)
}

// ParseSRT reads transcript.srt back into segments.
//
// It once parsed with fmt.Sscan, which takes a leading zero as octal: 08
// and 09 read as 0, so cues in minutes 8 and 9, or at seconds 8 and 9, moved
// back in time whenever the index was rebuilt from files.
// [Library.RepairTranscripts] fixes lectures indexed that way.
func ParseSRT(s string) []store.Segment {
	var out []store.Segment
	blocks := regexp.MustCompile(`\r?\n\r?\n`).Split(strings.TrimSpace(s), -1)
	for _, b := range blocks {
		lines := strings.Split(strings.TrimSpace(b), "\n")
		for i, ln := range lines {
			m := srtTime.FindStringSubmatch(ln)
			if m == nil {
				continue
			}
			text := strings.TrimSpace(strings.Join(lines[i+1:], " "))
			out = append(out, store.Segment{Idx: len(out), StartMs: srtMs(m[1], m[2], m[3], m[4]), EndMs: srtMs(m[5], m[6], m[7], m[8]), Text: text})
			break
		}
	}
	return out
}

// RepairTranscripts re-reads transcript.srt for lectures whose indexed
// segments run backwards in time, the mark of the old octal parse, and
// returns how many it repaired.
func (l *Library) RepairTranscripts(ctx context.Context) (int, error) {
	ids, err := l.Store.DisorderedTranscripts(ctx)
	if err != nil || len(ids) == 0 {
		return 0, err
	}
	n := 0
	for _, id := range ids {
		lec, err := l.Store.Lecture(ctx, id)
		if err != nil || lec.Dir == "" {
			continue
		}
		raw, err := os.ReadFile(filepath.Join(l.Abs(lec.Dir), "transcript.srt"))
		if err != nil {
			continue
		}
		if segs := ParseSRT(string(raw)); len(segs) > 0 && l.Store.ReplaceSegments(ctx, id, segs) == nil {
			n++
		}
	}
	return n, nil
}
