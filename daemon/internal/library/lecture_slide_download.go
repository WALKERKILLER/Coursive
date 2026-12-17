package library

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"github.com/walkerkiller/coursive/daemon/internal/vault"
	"os"
	"path"
	"strings"

	"github.com/walkerkiller/coursive/daemon/internal/canvas"
	"github.com/walkerkiller/coursive/daemon/internal/canvasfiles"
	"github.com/walkerkiller/coursive/daemon/internal/store"
	"github.com/walkerkiller/coursive/daemon/internal/vault/filecommit"
)

const slideDirectory = "slides"
const slideIndexName = "index.json"
const slideInventorySchema = "coursive/slides@1"

type SlideDownload struct {
	Name      string
	TSec      int64
	IsKey     bool
	RemoteURL string
}

type SlideDownloadTarget struct {
	Destination string
	CachedBytes int64
}

type slideInventory struct {
	Schema    string               `json:"schema"`
	LectureID string               `json:"lecture_id"`
	Items     []slideInventoryItem `json:"items"`
}

type slideInventoryItem struct {
	Idx   int    `json:"idx"`
	TSec  *int64 `json:"t_sec"`
	File  string `json:"file"`
	IsKey bool   `json:"is_key"`
}

type pendingSlideDownload struct {
	dir      string
	oldDir   os.FileInfo
	oldIndex []byte
	cached   []os.FileInfo
	targets  []SlideDownloadTarget
	mirror   *mirrorTx
	lease    *os.File
}

func (l *Library) DownloadSlides(ctx context.Context, lectureID string, inputs []SlideDownload, fetch func([]SlideDownloadTarget) error) error {
	if len(inputs) == 0 {
		return fileProblem("该节次没有 PPT 快照")
	}
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return err
	}
	defer root.Close()
	pending, err := l.beginSlideDownload(ctx, root, lectureID, inputs)
	if err != nil {
		return err
	}
	defer pending.lease.Close()
	err = fetch(pending.targets)
	l.commits.Lock()
	defer l.commits.Unlock()
	if err == nil {
		err = l.publishSlideDownload(ctx, root, lectureID, inputs, pending)
	}
	pending.mirror.finish(ctx, err)
	return err
}

func (l *Library) beginSlideDownload(ctx context.Context, root *os.Root, lectureID string, inputs []SlideDownload) (pendingSlideDownload, error) {
	var pending pendingSlideDownload
	l.commits.Lock()
	defer l.commits.Unlock()
	if err := l.recoverMirrors(ctx); err != nil {
		return pending, err
	}
	course, lec, dir, err := l.ensureLectureLocked(ctx, lectureID)
	if err != nil {
		return pending, err
	}
	if !hasCleanCoursePath(course, dir) || path.Dir(dir) != course.Dir+"/materials" {
		return pending, ErrStudyInvalid
	}
	if err := canvas.CheckedStudyDir(root, dir, false); err != nil {
		return pending, err
	}
	pending.dir = lec.Dir + "/" + slideDirectory
	pending.oldDir, err = root.Lstat(pending.dir)
	if err != nil && !errors.Is(err, os.ErrNotExist) {
		return pending, err
	}
	if pending.oldDir != nil {
		if !pending.oldDir.IsDir() {
			return pending, ErrStudyInvalid
		}
		pending.oldIndex, err = mirrorFileBytes(root, pending.dir+"/"+slideIndexName)
		if err != nil {
			return pending, err
		}
	}
	pending.cached = make([]os.FileInfo, len(inputs))
	pending.targets = make([]SlideDownloadTarget, len(inputs))
	seen := make(map[string]bool)
	for i, input := range inputs {
		if !validSlideName(input.Name) || seen[input.Name] {
			return pending, ErrStudyInvalid
		}
		seen[input.Name] = true
		rel := pending.dir + "/" + input.Name
		info, err := slideFile(root, rel)
		if err != nil {
			return pending, err
		}
		if info != nil && info.Size() > 0 {
			pending.cached[i] = info
			pending.targets[i].CachedBytes = info.Size()
		}
	}
	pending.mirror, pending.lease, err = l.beginCoursewareStage(ctx, root, dir, slideDownloadStage)
	if err != nil {
		return pending, err
	}
	stage := pending.mirror.j.CoursewareStage
	for _, child := range []string{stage + "/downloads", stage + "/output"} {
		if err := vault.At(root).Mkdir(child, 0700); err != nil {
			pending.mirror.finish(ctx, err)
			pending.lease.Close()
			return pending, err
		}
	}
	for i, input := range inputs {
		pending.targets[i].Destination = l.Abs(stage + "/downloads/" + input.Name)
	}
	return pending, nil
}

func validSlideName(name string) bool {
	return canvasfiles.PortablePath(name) && path.Base(name) == name && !strings.HasPrefix(name, ".")
}

func slideFile(root *os.Root, rel string) (os.FileInfo, error) {
	info, err := root.Lstat(rel)
	if errors.Is(err, os.ErrNotExist) {
		return nil, nil
	}
	if err == nil && !info.Mode().IsRegular() {
		return nil, canvas.FileChanged(rel)
	}
	return info, err
}

func (l *Library) publishSlideDownload(ctx context.Context, root *os.Root, lectureID string, inputs []SlideDownload, pending pendingSlideDownload) error {
	if err := ctx.Err(); err != nil {
		return err
	}
	lec, err := l.Store.Lecture(ctx, lectureID)
	if err != nil {
		return err
	}
	if lec.Dir+"/"+slideDirectory != pending.dir || canvas.CheckedStudyDir(root, lec.Dir, false) != nil {
		return canvas.FileChanged(pending.dir)
	}
	dir, err := root.Lstat(pending.dir)
	if pending.oldDir == nil {
		if !errors.Is(err, os.ErrNotExist) {
			return canvas.FileChanged(pending.dir)
		}
	} else if err != nil || !os.SameFile(pending.oldDir, dir) {
		return canvas.FileChanged(pending.dir)
	}
	course, err := l.Store.Course(ctx, lec.CourseID)
	if err != nil {
		return err
	}
	if !hasCleanCoursePath(course, lec.Dir) || path.Dir(lec.Dir) != course.Dir+"/materials" {
		return ErrStudyInvalid
	}

	mirror := pending.mirror
	stage := mirror.j.CoursewareStage
	output := stage + "/output"
	inventory := slideInventory{Schema: slideInventorySchema, LectureID: lectureID, Items: []slideInventoryItem{}}
	slides := make([]store.Slide, 0, len(inputs))
	var ready []string
	var size int64
	for i, input := range inputs {
		row := store.Slide{Idx: i + 1, TSec: input.TSec, IsKey: input.IsKey, RemoteURL: input.RemoteURL}
		rel := pending.dir + "/" + input.Name
		if expected := pending.cached[i]; expected != nil {
			got, err := slideFile(root, rel)
			if err != nil || got == nil || !os.SameFile(expected, got) || expected.Size() != got.Size() {
				return canvas.FileChanged(rel)
			}
			row.Path, size = rel, size+got.Size()
		} else {
			src := stage + "/downloads/" + input.Name
			info, err := slideFile(root, src)
			if err != nil {
				return err
			}
			if info != nil && info.Size() > 0 {
				if err := vault.At(root).Rename(src, output+"/"+input.Name); err != nil {
					return err
				}
				ready = append(ready, input.Name)
				row.Path, size = rel, size+info.Size()
			}
		}
		slides = append(slides, row)
		if row.Path != "" {
			inventory.Items = append(inventory.Items, slideInventoryItem{Idx: row.Idx, TSec: &row.TSec, IsKey: row.IsKey, File: input.Name})
		}
	}
	if len(inventory.Items) == 0 {
		return fileProblem("没有下载到 PPT 快照")
	}
	index, err := json.MarshalIndent(inventory, "", "  ")
	if err != nil {
		return err
	}
	after := store.Asset{LectureID: lectureID, Kind: "slides", Path: pending.dir, Bytes: size}
	after.Meta, _ = json.Marshal(map[string]int{"count": len(inventory.Items), "failed": len(inputs) - len(inventory.Items)})
	changes := []store.CourseAssetChange{{After: &after}}
	if current, err := l.Store.AssetAt(ctx, lectureID, "slides", pending.dir); err == nil {
		changes[0].Before = &current
	} else if !errors.Is(err, sql.ErrNoRows) {
		return err
	}
	manifest, err := l.lectureAssetManifest(ctx, root, course, lec, changes, true)
	if err != nil {
		return err
	}
	if pending.oldDir == nil {
		if err := filecommit.PrivateBytes(root, output+"/"+slideIndexName, index); err != nil {
			return err
		}
	}
	return l.Store.CommitSlideDownload(ctx, mirror.token(), after, slides, func() error {
		if pending.oldDir == nil {
			if err := mirror.move(root, output, pending.dir); err != nil {
				return err
			}
		} else {
			for _, name := range ready {
				if err := mirror.publishArtifactFile(root, output+"/"+name, pending.dir+"/"+name, true, nil); err != nil {
					return err
				}
			}
			if err := mirror.replaceRooted(root, pending.dir+"/"+slideIndexName, pending.oldIndex, index); err != nil {
				return err
			}
		}
		if err := syncDir(l.Abs(pending.dir)); err != nil {
			return err
		}
		if pending.oldDir == nil {
			if err := syncDir(l.Abs(lec.Dir)); err != nil {
				return err
			}
		}
		return mirror.replaceRooted(root, manifest.path, manifest.before, manifest.after)
	})
}
