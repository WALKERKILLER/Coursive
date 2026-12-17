package library

import (
	"context"
	"encoding/json"
	"io"
	"os"
	"path"
	"sync"

	"github.com/walkerkiller/coursive/daemon/internal/mineru"
)

type materialStamp struct {
	info      os.FileInfo
	change    int64
	cacheable bool
}

func statMaterial(f *os.File) (materialStamp, error) {
	info, err := f.Stat()
	if err != nil {
		return materialStamp{}, err
	}
	change, ok := materialChangeTime(f)
	return materialStamp{info, change, ok}, nil
}

func (s materialStamp) same(other materialStamp) bool {
	return s.cacheable == other.cacheable && s.change == other.change && os.SameFile(s.info, other.info) &&
		s.info.Size() == other.info.Size() && s.info.ModTime().Equal(other.info.ModTime())
}

type materialKeyCache struct {
	sync.Mutex
	values map[string]materialKeyEntry
}

type materialKeyEntry struct {
	stamp materialStamp
	key   string
}

func materialRecipeKey(f *os.File, label string, settings mineru.Status) string {
	options, _ := json.Marshal(settings.Options)
	return f.Name() + "\x00" + settings.Mode + "\x00" + path.Ext(label) + "\x00" + string(options)
}

func (l *Library) rememberMaterialKey(f *os.File, label string, settings mineru.Status, stamp materialStamp, key string) {
	if !stamp.cacheable {
		return
	}
	name := materialRecipeKey(f, label, settings)
	l.keys.Lock()
	defer l.keys.Unlock()
	if l.keys.values == nil {
		l.keys.values = make(map[string]materialKeyEntry)
	}
	if _, ok := l.keys.values[name]; !ok && len(l.keys.values) >= 64 {
		for old := range l.keys.values {
			delete(l.keys.values, old)
			break
		}
	}
	l.keys.values[name] = materialKeyEntry{stamp, key}
}

func (l *Library) passageParseKey(ctx context.Context, f *os.File, label string, settings mineru.Status, stamp materialStamp) (string, error) {
	if err := ctx.Err(); err != nil {
		return "", err
	}
	name := materialRecipeKey(f, label, settings)
	l.keys.Lock()
	hit, ok := l.keys.values[name]
	l.keys.Unlock()
	if ok && stamp.cacheable && stamp.same(hit.stamp) {
		return hit.key, nil
	}
	key, err := materialParseKey(ctx, io.NewSectionReader(f, 0, stamp.info.Size()), label, settings)
	if err != nil {
		return "", err
	}
	after, err := statMaterial(f)
	if err != nil {
		return "", err
	}
	if !stamp.same(after) {
		return "", ErrStudyConflict
	}
	l.rememberMaterialKey(f, label, settings, after, key)
	return key, nil
}
