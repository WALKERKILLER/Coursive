package asr

import (
	"crypto/rand"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"os"
	"path"
	"path/filepath"
	"strings"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/vault"
	"github.com/walkerkiller/coursive/daemon/internal/vault/filecommit"
)

// Where the engine and models live: Dir unless the user picked another
// folder, remembered in <Dir>/location.json. Only the entries below are
// managed there, so a shared folder keeps whatever else it holds.

var managed = []string{"engine", "models", "vad", "punct"}

// ErrInUse means a transcription is reading the models.
var ErrLocalInUse = errors.New("正在用本地模型转写，完成后再更改位置")

type location struct {
	Dir string `json:"dir"`
}

const locationFile = "location.json"

// Root is the folder that holds the engine and models.
func (m *LocalManager) Root() string {
	m.rootMu.RLock()
	r, loaded := m.root, m.rootLoaded
	m.rootMu.RUnlock()
	if loaded {
		return r
	}
	r = m.Dir
	var loc location
	if dir, err := vault.OpenExternalRoot(m.Dir); err == nil {
		b, err := dir.ReadFile(locationFile)
		dir.Close()
		if err == nil && json.Unmarshal(b, &loc) == nil && filepath.IsAbs(loc.Dir) {
			if abs, err := vault.ExternalPath(loc.Dir); err == nil {
				r = abs
			}
		}
	}
	m.rootMu.Lock()
	defer m.rootMu.Unlock()
	if !m.rootLoaded {
		m.root, m.rootLoaded = r, true
	}
	return m.root
}

func (m *LocalManager) setRoot(dir string) error {
	base, err := vault.CreateRoot(m.Dir, 0700)
	if err != nil {
		return err
	}
	defer base.Close()
	if filepath.Clean(dir) == filepath.Clean(m.Dir) {
		if err := base.Remove(locationFile); err != nil && !errors.Is(err, fs.ErrNotExist) {
			return err
		}
	} else {
		b, _ := json.Marshal(location{Dir: dir})
		if err := vault.Publish(base, locationFile, b); err != nil {
			return err
		}
	}
	m.rootMu.Lock()
	m.root, m.rootLoaded = dir, true
	m.rootMu.Unlock()
	return nil
}

// Location describes the storage folder for the settings page.
type modelLocation struct {
	Dir     string `json:"dir"`
	Default string `json:"default"`
	Custom  bool   `json:"custom"`
	Used    int64  `json:"used"` // bytes of engine and models
	Free    int64  `json:"free"` // bytes available there, -1 when unknown
}

func (m *LocalManager) Location() modelLocation {
	root := m.Root()
	l := modelLocation{Dir: root, Default: m.Dir, Custom: filepath.Clean(root) != filepath.Clean(m.Dir), Free: -1}
	if dir, err := vault.OpenExternalRoot(root); err == nil {
		defer dir.Close()
		for _, e := range managed {
			fs.WalkDir(dir.FS(), e, func(_ string, d fs.DirEntry, err error) error {
				if err == nil && d.Type().IsRegular() {
					if fi, err := d.Info(); err == nil {
						l.Used += fi.Size()
					}
				}
				return nil
			})
		}
		if free, err := freeSpace(root); err == nil {
			l.Free = free
		}
	}
	return l
}

// Relocate switches to dir ("" for the default). With move, the files in
// the current folder go along, in the background with progress; otherwise
// they stay where they are and dir is used as it is (models already there
// count as installed). inUse reports a transcription reading the models.
func (m *LocalManager) Relocate(dir string, move bool, inUse func() bool) error {
	if dir == "" {
		dir = m.Dir
	}
	if !filepath.IsAbs(dir) {
		return errors.New("请选择一个完整路径的文件夹")
	}
	dir, err := vault.ExternalPath(dir)
	if err != nil {
		return errors.New("请选择一个完整路径的文件夹")
	}
	if !m.reserveChange() {
		return ErrLocalRunning
	}
	defer m.releaseChange()
	old, err := vault.ExternalPath(m.Root())
	if err != nil {
		return err
	}
	if dir == old {
		return nil
	}
	if move && (within(dir, old) || within(old, dir)) {
		return errors.New("新位置不能在当前位置里面，也不能包含当前位置")
	}
	dst, err := writable(dir)
	if err != nil {
		return fmt.Errorf("不能写入这个文件夹：%w", err)
	}
	if inUse != nil && inUse() {
		dst.Close()
		return ErrLocalInUse
	}
	if !move {
		defer dst.Close()
		if _, _, err := inventory(dst); err != nil {
			return err
		}
		return m.setRoot(dir)
	}
	m.mu.Lock()
	m.st = LocalProgress{State: "running", Step: "移动到新位置", Note: dir}
	m.mu.Unlock()
	go func() {
		defer dst.Close()
		err := m.moveAll(old, dir, dst)
		m.update(func(p *LocalProgress) {
			p.Speed = 0
			if err != nil {
				p.State, p.Error = "failed", "移动失败："+err.Error()
			} else {
				p.State, p.Step = "done", "已移动"
			}
		})
	}()
	return nil
}

// within reports whether p is inside dir (or is dir).
func within(p, dir string) bool {
	rel, err := filepath.Rel(dir, p)
	return err == nil && rel != ".." && !strings.HasPrefix(rel, ".."+string(filepath.Separator))
}

func writable(dir string) (*os.Root, error) {
	root, err := vault.CreateRoot(dir, 0755)
	if err != nil {
		return nil, err
	}
	name := ".coursive-write-test-" + rand.Text()
	f, err := root.OpenFile(name, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0600)
	if err == nil {
		err = errors.Join(f.Close(), root.Remove(name))
	}
	if err != nil {
		root.Close()
		return nil, err
	}
	return root, nil
}

type modelEntry struct {
	name string
	info fs.FileInfo
	link string
}

// Validate both managed trees before moving anything. Relative library links
// are allowed only within their own directory, including the whole link chain.
func inventory(root *os.Root) ([]modelEntry, int64, error) {
	var entries []modelEntry
	var size int64
	for _, top := range managed {
		err := fs.WalkDir(root.FS(), top, func(name string, d fs.DirEntry, err error) error {
			if name == top && errors.Is(err, fs.ErrNotExist) {
				return nil
			}
			if err != nil {
				return err
			}
			if !vault.ValidRelative(name) || name == top && !d.IsDir() {
				return fs.ErrInvalid
			}
			info, err := d.Info()
			if err != nil {
				return err
			}
			item := modelEntry{name: name, info: info}
			switch {
			case info.IsDir():
			case info.Mode().IsRegular():
				size += info.Size()
			case info.Mode()&fs.ModeSymlink != 0:
				dir, err := vault.Directory(root, path.Dir(name), false)
				if err != nil {
					return err
				}
				defer dir.Close()
				item.link, err = dir.Readlink(path.Base(name))
				if err != nil || !vault.ValidRelative(filepath.ToSlash(item.link)) {
					return fs.ErrInvalid
				}
				if _, err := dir.Stat(path.Base(name)); err != nil {
					return err
				}
			default:
				return fs.ErrInvalid
			}
			entries = append(entries, item)
			return nil
		})
		if err != nil {
			return nil, 0, err
		}
	}
	return entries, size, nil
}

func (m *LocalManager) moveAll(from, to string, dst *os.Root) error {
	if _, _, err := inventory(dst); err != nil {
		return err
	}
	src, err := vault.OpenExternalRoot(from)
	if errors.Is(err, fs.ErrNotExist) {
		return m.setRoot(to)
	}
	if err != nil {
		return err
	}
	defer src.Close()
	old, err := vault.RootPath(src)
	if err != nil {
		return err
	}
	next, err := vault.RootPath(dst)
	if err != nil {
		return err
	}
	if within(old, next) || within(next, old) {
		return errors.New("新位置不能在当前位置里面，也不能包含当前位置")
	}
	entries, total, err := inventory(src)
	if err != nil {
		return err
	}
	tr := &moveTracker{m: m, total: total, start: time.Now()}
	m.update(func(p *LocalProgress) { p.Total = total })
	for _, item := range entries {
		if err := item.copyTo(src, dst, tr); err != nil {
			return err
		}
	}
	// Validate the merged links and publish the new location before removing
	// originals. A failed copy or settings write leaves the old tree usable.
	if _, _, err := inventory(dst); err != nil {
		return err
	}
	for _, item := range entries {
		copied, err := dst.Lstat(item.name)
		if err != nil || copied.Mode().Type() != item.info.Mode().Type() || os.SameFile(copied, item.info) {
			return fs.ErrInvalid
		}
	}
	if err := m.setRoot(to); err != nil {
		return err
	}
	for i := len(entries) - 1; i >= 0; i-- {
		item := entries[i]
		live, err := src.Lstat(item.name)
		if err != nil || !os.SameFile(live, item.info) {
			return fs.ErrInvalid
		}
		if live.Mode().IsRegular() &&
			(live.Size() != item.info.Size() || !live.ModTime().Equal(item.info.ModTime())) {
			return fs.ErrInvalid
		}
		if err := vault.At(src).Remove(item.name); err != nil {
			return err
		}
	}
	return nil
}

type moveTracker struct {
	m     *LocalManager
	total int64
	done  int64
	start time.Time
	last  time.Time
}

func (t *moveTracker) add(n int64) {
	t.done += n
	if now := time.Now(); now.Sub(t.last) > 200*time.Millisecond || t.done == t.total {
		t.last = now
		speed := float64(t.done) / max(now.Sub(t.start).Seconds(), 0.001)
		t.m.update(func(p *LocalProgress) { p.Done, p.Speed = t.done, speed })
	}
}

// A pre-existing entry wins a merge. A late arrival must never be replaced.
func (item modelEntry) copyTo(src, dst *os.Root, tr *moveTracker) error {
	dir, err := vault.Directory(dst, path.Dir(item.name), false)
	if err != nil {
		return err
	}
	defer dir.Close()
	leaf := path.Base(item.name)
	existing, err := dir.Lstat(leaf)
	if err == nil {
		if existing.Mode().Type() != item.info.Mode().Type() {
			return fs.ErrExist
		}
		if item.info.Mode().IsRegular() {
			tr.add(item.info.Size())
		}
		return nil
	}
	if !errors.Is(err, fs.ErrNotExist) {
		return err
	}
	switch {
	case item.info.IsDir():
		return dir.Mkdir(leaf, item.info.Mode().Perm()|0700)
	case item.link != "":
		return dir.Symlink(item.link, leaf)
	default:
		return copyFile(src, item.name, dir, leaf, item.info.Mode().Perm(), tr)
	}
}

func copyFile(src *os.Root, from string, dst *os.Root, name string, perm fs.FileMode, tr *moveTracker) error {
	in, err := vault.OpenFile(src, from)
	if err != nil {
		return err
	}
	defer in.Close()
	return filecommit.Create(dst, name, io.TeeReader(in, tr), perm)
}

func (t *moveTracker) Write(b []byte) (int, error) {
	t.add(int64(len(b)))
	return len(b), nil
}

// AvailableBytes reports the free disk space on the volume containing dir.
func AvailableBytes(dir string) (int64, error) { return freeSpace(dir) }
