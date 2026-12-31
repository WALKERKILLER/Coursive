package courses

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path"
	"path/filepath"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/canvas"
	"github.com/walkerkiller/coursive/daemon/internal/store"
	"github.com/walkerkiller/coursive/daemon/internal/vault"
	"github.com/walkerkiller/coursive/daemon/internal/vault/filecommit"
)

// SetRecordingFolder chooses where new recordings go. Empty means the library.
func (l *Service) SetRecordingFolder(folder string) { l.recordingFolder.Store(&folder) }

func (l *Service) RecordingFolder() string {
	if p := l.recordingFolder.Load(); p != nil {
		return *p
	}
	return ""
}

// FolderAvailable reports whether a chosen folder exists now. It is never
// created here: a missing one usually means an unplugged drive.
func FolderAvailable(folder string) bool {
	info, err := os.Stat(folder)
	return err == nil && info.IsDir()
}

func (l *Service) downloadRecording(ctx context.Context, lectureID, folder string, metadata LectureVideoMetadata, fetch func(dest string, publish func(ready string) error) error) error {
	dest, err := l.reserveRecording(ctx, lectureID, folder)
	if err != nil {
		return err
	}
	defer l.releaseArtifactDownload(recordingKey(lectureID))
	return fetch(dest, func(ready string) error {
		// The reserved name was free, so a file there now is not this download.
		if ready != dest+".part" {
			return canvas.FileChanged(filepath.Base(dest))
		}
		info, err := os.Lstat(ready)
		if err != nil {
			return err
		}
		if !info.Mode().IsRegular() {
			return canvas.FileChanged(filepath.Base(ready))
		}
		if info.Size() == 0 {
			return fileProblem("下载的录像为空")
		}
		meta, err := json.Marshal(metadata)
		if err != nil {
			return err
		}
		if err := publishRecording(ready, dest); err != nil {
			return err
		}
		if err := l.Store.FinishRecording(ctx, store.Recording{LectureID: lectureID, Path: dest, Size: info.Size(),
			Modified: info.ModTime().Unix(), Meta: meta}, metadata.DurationS, metadata.Thumb); err != nil {
			// Keep the transfer for a retry.
			return errors.Join(err, publishRecording(dest, ready))
		}
		return nil
	})
}

func recordingKey(lectureID string) string { return "recording:" + lectureID }

func publishRecording(ready, dest string) error {
	root, err := os.OpenRoot(filepath.Dir(dest))
	if err != nil {
		return err
	}
	defer root.Close()
	return filecommit.MoveFree(root, filepath.Base(ready), filepath.Base(dest))
}

func (l *Service) reserveRecording(ctx context.Context, id, folder string) (string, error) {
	l.Commits.Lock()
	defer l.Commits.Unlock()
	if err := l.RecoverMirrors(ctx); err != nil {
		return "", err
	}
	if !FolderAvailable(folder) {
		return "", errors.New("找不到录像文件夹，请连接磁盘或在设置中重新选择")
	}
	course, lec, _, err := l.ensureLectureLocked(ctx, id)
	if err != nil {
		return "", err
	}
	previous, err := l.Store.Recording(ctx, id)
	if err != nil && !errors.Is(err, sql.ErrNoRows) {
		return "", err
	}
	if _, busy := l.artifactDownloads[recordingKey(id)]; busy {
		return "", canvas.FileChanged(DownloadedVideoFilename)
	}
	if err == nil && previous.Size == 0 {
		_, occupied := os.Lstat(previous.Path)
		if errors.Is(occupied, os.ErrNotExist) && filepath.Dir(filepath.Dir(previous.Path)) == filepath.Clean(folder) && FolderAvailable(filepath.Dir(previous.Path)) {
			// Resume with the checkpoint this download left.
			return previous.Path, l.reserveArtifactDownloadLocked(recordingKey(id))
		}
		removeRecordingParts(previous.Path)
	}
	root, err := os.OpenRoot(folder)
	if err != nil {
		return "", err
	}
	defer root.Close()
	dir := path.Base(course.Dir)
	if err := vault.At(root).Mkdir(dir, 0o755); err != nil && !errors.Is(err, os.ErrExist) {
		return "", err
	}
	if info, err := root.Lstat(dir); err != nil || !info.IsDir() {
		return "", canvas.FileChanged(dir)
	}
	dest, err := l.freeRecordingPath(ctx, id, filepath.Join(folder, dir), path.Base(lec.Dir))
	if err != nil {
		return "", err
	}
	if err := l.reserveArtifactDownloadLocked(recordingKey(id)); err != nil {
		return "", err
	}
	if err := l.Store.ReserveRecording(ctx, id, dest); err != nil {
		delete(l.artifactDownloads, recordingKey(id))
		return "", err
	}
	return dest, nil
}

// The folder is the learner's. A name in use is never taken over.
func (l *Service) freeRecordingPath(ctx context.Context, id, dir, name string) (string, error) {
	for n := 1; n < 1000; n++ {
		dest := filepath.Join(dir, name+".mp4")
		if n > 1 {
			dest = filepath.Join(dir, fmt.Sprintf("%s (%d).mp4", name, n))
		}
		taken, err := l.Store.RecordingPathTaken(ctx, id, dest)
		if err != nil {
			return "", err
		}
		for _, p := range []string{dest, dest + ".part", dest + ".part.json"} {
			if _, err := os.Lstat(p); err == nil {
				taken = true
			} else if !errors.Is(err, os.ErrNotExist) {
				return "", err
			}
		}
		if !taken {
			return dest, nil
		}
	}
	return "", canvas.FileChanged(name)
}

func removeRecordingParts(dest string) (freed int64) {
	root, err := os.OpenRoot(filepath.Dir(dest))
	if err != nil {
		return 0
	}
	defer root.Close()
	name := filepath.Base(dest)
	for _, p := range []string{name + ".part", name + ".part.json"} {
		if info, err := root.Lstat(p); err == nil && info.Mode().IsRegular() && vault.At(root).Remove(p) == nil {
			freed += info.Size()
		}
	}
	return freed
}

// removeRecording deletes a recording kept outside the library. A file that
// changed since the download belongs to the learner and is only forgotten.
func (l *Service) removeRecording(ctx context.Context, id string) (int64, error) {
	l.Commits.Lock()
	defer l.Commits.Unlock()
	if _, busy := l.artifactDownloads[recordingKey(id)]; busy {
		return 0, canvas.FileChanged(DownloadedVideoFilename)
	}
	r, err := l.Store.Recording(ctx, id)
	if errors.Is(err, sql.ErrNoRows) {
		return 0, nil
	}
	if err != nil {
		return 0, err
	}
	dir, name := filepath.Base(filepath.Dir(r.Path)), filepath.Base(r.Path)
	root, err := os.OpenRoot(filepath.Dir(filepath.Dir(r.Path)))
	if err != nil {
		return 0, errors.New("录像所在的磁盘未连接，请连接后再删除")
	}
	defer root.Close()
	freed := removeRecordingParts(r.Path)
	info, err := root.Lstat(dir + "/" + name)
	switch {
	case errors.Is(err, os.ErrNotExist):
	case err != nil:
		return freed, err
	case r.Size > 0 && info.Mode().IsRegular() && info.Size() == r.Size && sameSecond(info.ModTime(), r.Modified):
		if err := vault.At(root).Remove(dir + "/" + name); err != nil {
			return freed, err
		}
		freed += info.Size()
	}
	vault.At(root).Remove(dir) // only when empty
	return freed, l.Store.ForgetRecording(ctx, id)
}

// FAT volumes keep times to two seconds.
func sameSecond(got time.Time, recorded int64) bool {
	d := got.Unix() - recorded
	return d >= -2 && d <= 2
}

// A recording that synced or was downloaded into the library stays there.
func (l *Service) libraryHoldsVideo(ctx context.Context, id string) (bool, error) {
	lec, err := l.Store.Lecture(ctx, id)
	if err != nil {
		return false, err
	}
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return false, err
	}
	defer root.Close()
	assets, err := l.Store.Assets(ctx, id)
	if err != nil {
		return false, err
	}
	paths := []string{}
	if lec.Dir != "" {
		paths = append(paths, lec.Dir+"/"+DownloadedVideoFilename)
	}
	for _, a := range assets {
		if a.Kind == "video" {
			paths = append(paths, a.Path)
		}
	}
	for _, p := range paths {
		if info, err := root.Stat(p); err == nil && info.Mode().IsRegular() && info.Size() > 0 {
			return true, nil
		}
	}
	return false, nil
}
