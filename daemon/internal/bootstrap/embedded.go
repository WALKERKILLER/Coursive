package bootstrap

import (
	"context"
	"errors"
	"sync"
	"time"
)

// Embedded owns a single daemon until its Run function has released all resources.
type Embedded struct {
	mu      sync.Mutex
	current *embeddedRun
}

type embeddedRun struct {
	ctx           context.Context
	cancel        context.CancelFunc
	started, done chan struct{}
	ready         Ready
	web           WebHostConfig
	err           error
}

func (e *Embedded) Start(run func(context.Context, func(Ready, WebHostConfig)) error) (Ready, error) {
	e.mu.Lock()
	r := e.current
	if r == nil {
		ctx, cancel := context.WithCancel(context.Background())
		r = &embeddedRun{ctx: ctx, cancel: cancel, started: make(chan struct{}), done: make(chan struct{})}
		e.current = r
		go func() {
			err := run(ctx, func(info Ready, web WebHostConfig) {
				r.ready, r.web = info, web
				close(r.started)
			})
			if err == nil {
				err = errors.New("daemon stopped")
			}
			e.mu.Lock()
			r.err = err
			e.current = nil
			close(r.done)
			cancel()
			e.mu.Unlock()
		}()
	}
	e.mu.Unlock()
	select {
	case <-r.done:
		return Ready{}, r.err
	case <-r.ctx.Done():
		return Ready{}, errors.New("daemon is stopping")
	case <-r.started:
		if r.ctx.Err() != nil {
			return Ready{}, errors.New("daemon is stopping")
		}
		return r.ready, nil
	}
}

func (e *Embedded) Config() (WebHostConfig, bool) {
	e.mu.Lock()
	defer e.mu.Unlock()
	r := e.current
	if r != nil && r.ctx.Err() == nil {
		select {
		case <-r.started:
			return r.web, true
		default:
		}
	}
	return WebHostConfig{}, false
}

func (e *Embedded) Stop(timeout time.Duration) bool {
	e.mu.Lock()
	r := e.current
	if r != nil {
		r.cancel()
	}
	e.mu.Unlock()
	if r == nil {
		return true
	}
	timer := time.NewTimer(timeout)
	defer timer.Stop()
	select {
	case <-r.done:
		return true
	case <-timer.C:
		return false
	}
}
