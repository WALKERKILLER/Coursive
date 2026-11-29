package datasync

import (
	"context"
	"errors"
	"log/slog"
	"time"
)

const (
	pollInterval    = 5 * time.Second
	webdavInterval  = 30 * time.Minute
	webdavSaveDelay = 2 * time.Minute
	folderSaveDelay = 2 * time.Second
)

type pendingSync struct {
	timer *time.Timer
}

// Run polls the current connection after startup.
func (s *Service) Run(ctx context.Context) {
	s.cleanImports(24 * time.Hour)
	select {
	case <-ctx.Done():
		return
	case <-time.After(20 * time.Second):
	}
	t := time.NewTicker(pollInterval)
	defer t.Stop()
	for {
		s.runAutomaticSync(ctx, nil)
		select {
		case <-ctx.Done():
			return
		case <-t.C:
		}
	}
}

// Soon coalesces local saves into one automatic round.
func (s *Service) Soon(ctx context.Context) {
	if ctx.Err() != nil {
		return
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	s.loadLocked()
	if !s.cfg.Auto || !s.cfg.configured() {
		return
	}
	s.cancelPendingSyncLocked()
	delay := webdavSaveDelay
	if s.cfg.Kind == "folder" {
		delay = folderSaveDelay
	}
	pending := &pendingSync{}
	s.pendingSync = pending
	s.scheduleSyncLocked(ctx, pending, delay)
}

func (s *Service) cancelPendingSyncLocked() {
	if s.pendingSync != nil {
		s.pendingSync.timer.Stop()
		s.pendingSync = nil
	}
}

func (s *Service) resetAutomaticSyncLocked() {
	s.cancelPendingSyncLocked()
	s.lastPoll = time.Time{}
}

func (s *Service) scheduleSyncLocked(ctx context.Context, pending *pendingSync, delay time.Duration) {
	pending.timer = time.AfterFunc(delay, func() { s.runAutomaticSync(ctx, pending) })
}

func (s *Service) automaticSyncDueLocked(pending *pendingSync) bool {
	if !s.cfg.Auto || !s.cfg.configured() {
		return false
	}
	if pending != nil {
		return pending == s.pendingSync
	}
	return s.cfg.Kind == "folder" || time.Since(s.lastPoll) >= webdavInterval
}

// Admission rechecks the pending work inside the transfer gate.
func (s *Service) admitAutomaticSyncLocked(pending *pendingSync) bool {
	if !s.automaticSyncDueLocked(pending) {
		return false
	}
	if pending != nil {
		s.pendingSync = nil
	} else {
		s.lastPoll = time.Now()
	}
	return true
}

func (s *Service) runAutomaticSync(ctx context.Context, pending *pendingSync) {
	s.mu.Lock()
	s.loadLocked()
	due := s.automaticSyncDueLocked(pending)
	s.mu.Unlock()
	if !due {
		return
	}
	round, cancel := context.WithTimeout(ctx, 2*time.Hour)
	defer cancel()
	_, err := s.sync(round, func() bool { return s.admitAutomaticSyncLocked(pending) })
	if errors.Is(err, ErrBusy) {
		if pending != nil {
			s.mu.Lock()
			if s.pendingSync == pending && ctx.Err() == nil {
				s.scheduleSyncLocked(ctx, pending, pollInterval)
			}
			s.mu.Unlock()
		}
	} else if err != nil && ctx.Err() == nil {
		slog.Warn("automatic sync", "err", err)
	}
}

// SyncFolderOnResume only starts an automatic round for a configured course folder.
func (s *Service) SyncFolderOnResume(ctx context.Context) (Result, error) {
	return s.sync(ctx, func() bool {
		return s.cfg.Kind == "folder" && s.cfg.Auto && s.cfg.configured()
	})
}
