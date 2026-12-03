package jobs

import (
	"context"
	"database/sql"
	"errors"
)

var ErrJobStillActive = errors.New("该任务正在进行，请先取消")
var errRemovalInProgress = errors.New("正在删除该任务，请稍后再试")

// Hold off new work until the worker has closed its files and published its
// final job record, then keep that reservation until removal has settled.
func (m *Manager) reserveJobRemoval(ctx context.Context, id string, cancelWorker bool) (func(), error) {
	m.mu.Lock()
	if m.removing[id] {
		m.mu.Unlock()
		return nil, errRemovalInProgress
	}
	rc := m.running[id]
	if !cancelWorker {
		if rc != nil {
			m.mu.Unlock()
			return nil, ErrJobStillActive
		}
		j, err := m.St.Job(ctx, id)
		if err != nil && !errors.Is(err, sql.ErrNoRows) {
			m.mu.Unlock()
			return nil, err
		}
		if j.State == "running" || j.State == "queued" {
			m.mu.Unlock()
			return nil, ErrJobStillActive
		}
	}
	m.removing[id] = true
	delete(m.retry, id)
	if rc != nil {
		rc.reason.Store("canceled")
		rc.cancel()
	}
	m.mu.Unlock()
	release := func() {
		m.mu.Lock()
		delete(m.removing, id)
		m.mu.Unlock()
		m.poke()
	}
	if rc != nil {
		select {
		case <-rc.done:
		case <-ctx.Done():
			release()
			return nil, ctx.Err()
		}
	}
	return release, nil
}

func (m *Manager) deleteJob(ctx context.Context, id string) error {
	if err := m.St.DeleteJob(ctx, id); err != nil {
		return err
	}
	m.clearRetry(id)
	m.Bus.Publish("job_removed", map[string]string{"id": id})
	return nil
}

func (m *Manager) Remove(ctx context.Context, id string) error {
	release, err := m.reserveJobRemoval(ctx, id, true)
	if err != nil {
		return err
	}
	defer release()
	return m.deleteJob(ctx, id)
}

// RemoveLectureAsset is used by the library screen and post-transcript cleanup.
func (m *Manager) RemoveLectureAsset(ctx context.Context, lectureID, kind string) (int64, error) {
	id := jobID(lectureID, kind)
	release, err := m.reserveJobRemoval(ctx, id, false)
	if err != nil {
		return 0, err
	}
	defer release()
	freed, err := m.Lib.RemoveAsset(ctx, lectureID, kind)
	if err == nil {
		if j, err := m.St.Job(ctx, id); err == nil && j.State == "done" {
			m.deleteJob(ctx, id)
		}
	}
	return freed, err
}

// RemoveFiles deletes the artifact files a job produced and the job record.
func (m *Manager) RemoveFiles(ctx context.Context, id string) (int64, error) {
	release, err := m.reserveJobRemoval(ctx, id, true)
	if err != nil {
		return 0, err
	}
	defer release()
	j, err := m.St.Job(ctx, id)
	if err != nil {
		return 0, err
	}
	if j.State != "done" && j.State != "canceled" {
		j.State = "canceled"
		if err := m.St.PutJob(ctx, j); err != nil {
			return 0, err
		}
		m.Bus.Publish("job", j)
	}
	freed, err := m.Lib.RemoveAsset(ctx, j.LectureID, j.Kind)
	if err != nil {
		return freed, err
	}
	if err := m.deleteJob(ctx, id); err != nil {
		return freed, err
	}
	m.Bus.Publish("lecture_changed", map[string]string{"lecture_id": j.LectureID, "course_id": j.CourseID})
	return freed, nil
}
