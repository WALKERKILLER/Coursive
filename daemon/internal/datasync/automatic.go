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
	webdavSaveDelay = 12 * time.Second
	folderSaveDelay = 2 * time.Second
)

type pendingSync struct {
	timer *time.Timer
}

// Run polls the current connection after startup.
func (s *Service) Run(ctx context.Context) {
	s.cleanImports(24 * time.Hour)
	s.mu.Lock()
	s.loadLocked()
	dirty := s.cfg.PendingSave
	s.mu.Unlock()
	if dirty {
		s.runAutomaticSync(ctx, nil)
	}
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
	if !s.cfg.FullLibrary || !s.cfg.Auto || !s.cfg.configured() {
		return
	}
	s.saveGeneration++
	if !s.cfg.PendingSave {
		s.cfg.PendingSave = true
		s.saveLocked()
	}
	s.cancelPendingSyncLocked()
	delay := webdavSaveDelay
	if s.cfg.URL == "" {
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
	s.lastResume = time.Time{}
}

func (s *Service) scheduleSyncLocked(ctx context.Context, pending *pendingSync, delay time.Duration) {
	pending.timer = time.AfterFunc(delay, func() { s.runAutomaticSync(ctx, pending) })
}

func (s *Service) automaticSyncDueLocked(pending *pendingSync) bool {
	if !s.cfg.FullLibrary || !s.cfg.Auto || !s.cfg.configured() {
		return false
	}
	if pending != nil {
		return pending == s.pendingSync
	}
	return s.cfg.PendingSave && s.pendingSync == nil || s.cfg.URL == "" || time.Since(s.lastPoll) >= webdavInterval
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

// SyncFolderOnResume keeps compatibility with clients that used the old route.
func (s *Service) SyncFolderOnResume(ctx context.Context) (Result, error) {
	return s.sync(ctx, func() bool {
		if !s.cfg.FullLibrary || !s.cfg.Auto || !s.cfg.configured() || s.cfg.URL != "" && time.Since(s.lastResume) < 20*time.Second {
			return false
		}
		s.lastResume = time.Now()
		return true
	})
}

// Flush marks work durable before a background transfer can be admitted.
func (s *Service) MarkPending() error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.loadLocked()
	if !s.cfg.FullLibrary || !s.cfg.Auto || !s.cfg.configured() {
		return nil
	}
	s.saveGeneration++
	next := s.cfg
	next.PendingSave = true
	if err := s.persistConfigLocked(next); err != nil {
		return err
	}
	s.cfg = next
	return nil
}
func (s *Service) Flush(ctx context.Context) (Result, error) {
	return s.sync(ctx, func() bool { return s.cfg.FullLibrary && s.cfg.Auto && s.cfg.PendingSave })
}
