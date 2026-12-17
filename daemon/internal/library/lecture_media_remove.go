package library

import (
	"context"
	"errors"
	"maps"
	"os"
	"path"
	"slices"
	"strings"

	"github.com/walkerkiller/coursive/daemon/internal/store"
)

func (l *Library) removeLectureMedia(ctx context.Context, lectureID, kind string) (int64, error) {
	l.mirrorMu.Lock()
	defer l.mirrorMu.Unlock()
	if err := l.recoverMirrors(ctx); err != nil {
		return 0, err
	}
	lec, err := l.Store.Lecture(ctx, lectureID)
	if err != nil {
		return 0, err
	}
	if lec.Dir == "" {
		return 0, l.Store.CommitMediaRemoval(ctx, "", lectureID, kind, nil)
	}
	course, err := l.Store.Course(ctx, lec.CourseID)
	if err != nil {
		return 0, err
	}
	if !hasCleanCoursePath(course, lec.Dir) || path.Dir(lec.Dir) != course.Dir {
		return 0, ErrStudyInvalid
	}
	assets, err := l.Store.Assets(ctx, lectureID)
	if err != nil {
		return 0, err
	}
	var changes []store.CourseAssetChange
	paths := make(map[string]struct{})
	if kind == "slides" {
		paths[lec.Dir+"/"+slideDirectory] = struct{}{}
	} else {
		if _, busy := l.artifactDownloads[lec.Dir+"/"+DownloadedVideoFilename]; busy {
			return 0, fileChanged(lec.Dir + "/" + DownloadedVideoFilename)
		}
		// A canceled download can have a checkpoint before any asset is registered,
		// and a synced lecture can hold the standard file without one.
		paths[lec.Dir+"/"+DownloadedVideoFilename] = struct{}{}
		paths[lec.Dir+"/"+DownloadedVideoFilename+".part"] = struct{}{}
		paths[lec.Dir+"/"+DownloadedVideoFilename+".part.json"] = struct{}{}
	}
	for _, asset := range assets {
		if asset.Kind != kind {
			continue
		}
		if !hasCleanCoursePath(course, asset.Path) || !strings.HasPrefix(asset.Path, lec.Dir+"/") {
			return 0, ErrStudyInvalid
		}
		changes = append(changes, store.CourseAssetChange{Before: &asset})
		paths[asset.Path] = struct{}{}
		if kind == "video" {
			paths[asset.Path+".part"] = struct{}{}
			paths[asset.Path+".part.json"] = struct{}{}
		}
	}
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return 0, err
	}
	defer root.Close()
	if kind == "video" {
		// A downloaded video is also published as a course material under
		// materials/录像; leaving that copy keeps the disk space and the
		// video in the course materials list.
		if err := l.addPublishedVideoCopy(root, course, lec, paths); err != nil {
			return 0, err
		}
	}
	if err := checkedStudyDir(root, lec.Dir, false); errors.Is(err, os.ErrNotExist) {
		return 0, l.Store.CommitMediaRemoval(ctx, "", lectureID, kind, nil)
	} else if err != nil {
		return 0, err
	}
	if kind == "slides" {
		lease, err := acquireArtifactLease(root, slideDownloadStage, lec.Dir)
		if err != nil {
			return 0, err
		}
		if lease == nil {
			return 0, fileChanged(lec.Dir + "/" + slideDirectory)
		}
		defer lease.Close()
	}
	files, err := lectureMediaRemovalFiles(root, lec.Dir, paths, kind == "slides")
	if err != nil {
		return 0, err
	}
	if kind == "slides" {
		for _, file := range files {
			// The standard slide directory may exist before its index is rebuilt.
			changes = append(changes, store.CourseAssetChange{Before: &store.Asset{
				LectureID: lectureID, Kind: kind, Path: file.path,
			}})
		}
	}
	manifest, err := l.lectureAssetManifest(ctx, root, course, lec, changes, true)
	if err != nil {
		return 0, err
	}
	return l.commitAssetRemoval(ctx, root, lec.Dir, files, manifest, func(token string, publish func() error) error {
		return l.Store.CommitMediaRemoval(ctx, token, lectureID, kind, publish)
	})
}

// addPublishedVideoCopy queues the course-material copy published from the
// lecture's video, plus its receipt, so removing the video frees that space
// too. Only the copy the receipt describes is touched: a file the learner
// replaced or edited is left alone.
func (l *Library) addPublishedVideoCopy(root *os.Root, course store.Course, lec store.Lecture, paths map[string]struct{}) error {
	if !strings.HasPrefix(lec.Dir, course.Dir+"/") {
		return nil
	}
	inner := strings.TrimPrefix(lec.Dir, course.Dir+"/") + "/" + DownloadedVideoFilename
	courseRoot, err := openMaterialDirectory(root, course.Dir)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return nil
		}
		return err
	}
	defer courseRoot.Close()
	state, err := openMaterialDirectory(courseRoot, "canvas-material-receipts")
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return nil
		}
		return err
	}
	defer state.Close()
	key := studyHash(inner)
	var receipt materialReceipt
	if err := readMaterialReceipt(state, key+".json", &receipt); err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return nil
		}
		return err
	}
	if !validMaterialPath(receipt.Destination, false) || path.Dir(receipt.Destination) != "录像" {
		return nil
	}
	copyPath := course.Dir + "/materials/" + receipt.Destination
	info, err := root.Lstat(copyPath)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return nil
		}
		return err
	}
	if !info.Mode().IsRegular() || info.Size() != receipt.Size {
		return nil
	}
	paths[copyPath] = struct{}{}
	paths[course.Dir+"/canvas-material-receipts/"+key+".json"] = struct{}{}
	return nil
}

func lectureMediaRemovalFiles(root *os.Root, dir string, paths map[string]struct{}, slides bool) ([]assetRemovalFile, error) {
	var files []assetRemovalFile
	covered := make(map[string]bool)
nextPath:
	for _, rel := range slices.Sorted(maps.Keys(paths)) {
		if slides {
			for p := path.Dir(rel); p != dir; p = path.Dir(p) {
				if covered[p] {
					continue nextPath // The whole slide tree will move as one unit.
				}
			}
		}
		file, err := readAssetRemovalFile(root, rel, slides)
		if err != nil {
			return nil, err
		}
		if file.info != nil {
			files = append(files, file)
			covered[rel] = slides
		}
	}
	return files, nil
}
