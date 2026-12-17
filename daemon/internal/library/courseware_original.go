package library

import (
	"bytes"
	"context"
	"encoding/json"
	"os"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/canvas"
	"github.com/walkerkiller/coursive/daemon/internal/store"
)

type coursewareDestination struct {
	course  store.Course
	lecture store.Lecture
	path    string
	asset   *store.Asset
}

// publishCoursewareOriginal joins the ready original, its index row and the
// lecture manifest. The caller holds commits and settles the journal.
func (l *Library) publishCoursewareOriginal(ctx context.Context, root *os.Root, mirror *mirrorTx, target coursewareDestination, ready string, metadata CoursewareMeta, rollbackHash *string) (store.Asset, error) {
	f, err := canvas.CourseFileOpen(root, ready)
	if err != nil {
		return store.Asset{}, err
	}
	info, err := f.Stat()
	f.Close()
	if err != nil {
		return store.Asset{}, err
	}
	if info.Size() == 0 {
		return store.Asset{}, fileProblem("课件是空文件")
	}
	var after store.Asset
	if target.asset != nil {
		after = *target.asset
	} else {
		meta, err := json.Marshal(metadata)
		if err != nil {
			return store.Asset{}, err
		}
		after = store.Asset{LectureID: target.lecture.ID, Kind: "courseware", Path: target.path, CreatedAt: time.Now().Unix(), Meta: meta}
	}
	after.Bytes = info.Size()
	changes := []store.CourseAssetChange{{Before: target.asset, After: &after}}
	manifest, err := l.lectureAssetManifest(ctx, root, target.course, target.lecture, changes, true)
	if err != nil {
		return store.Asset{}, err
	}
	if ready == target.path && target.asset != nil && after.Bytes == target.asset.Bytes &&
		bytes.Equal(manifest.before, manifest.after) {
		return after, nil
	}
	err = l.Store.CommitCourseFiles(ctx, mirror.token(), changes, nil, func() error {
		if err := mirror.publishArtifactFile(root, ready, target.path, !metadata.Uploaded, rollbackHash); err != nil {
			return err
		}
		return mirror.replaceRooted(root, manifest.path, manifest.before, manifest.after)
	})
	if err != nil {
		return store.Asset{}, err
	}
	return after, nil
}
