//go:build ios && cgo

// Package main exposes the embedded daemon to the iPad runner.
package main

/*
#include <stdlib.h>
typedef char* (*CoursiveService)(const char*);
static inline char* invokeService(CoursiveService fn, const char* request) {
    return fn(request);
}
*/
import "C"

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"os"
	"path/filepath"
	"runtime"
	"sync"
	"unsafe"

	"golang.org/x/sys/unix"

	"github.com/walkerkiller/coursive/daemon/internal/bootstrap"
	"github.com/walkerkiller/coursive/daemon/internal/library"
)

type services struct{ call C.CoursiveService }

type nativeRequest struct {
	Op     string  `json:"op"`
	Source string  `json:"source,omitempty"`
	Output string  `json:"output,omitempty"`
	Page   int     `json:"page,omitempty"`
	Start  float64 `json:"start,omitempty"`
	End    float64 `json:"end,omitempty"`
	Video  bool    `json:"video,omitempty"`
}

type nativeReply struct {
	Error   string  `json:"error"`
	Limit   bool    `json:"limit"`
	Path    string  `json:"path"`
	Lease   string  `json:"lease"`
	Seconds float64 `json:"seconds"`
}

func (s services) invoke(ctx context.Context, q nativeRequest) (nativeReply, error) {
	var out nativeReply
	if e := ctx.Err(); e != nil {
		return out, e
	}
	data, e := json.Marshal(q)
	if e != nil {
		return out, e
	}
	arg := C.CString(string(data))
	defer C.free(unsafe.Pointer(arg))
	result := C.invokeService(s.call, arg)
	if result == nil {
		return out, errors.New("native service unavailable")
	}
	defer C.free(unsafe.Pointer(result))
	if e = json.Unmarshal([]byte(C.GoString(result)), &out); e != nil {
		return out, e
	}
	if out.Limit {
		return out, library.ErrStudyLimit
	}
	if out.Error != "" {
		return out, errors.New(out.Error)
	}
	return out, ctx.Err()
}

func (s services) Render(ctx context.Context, source, output string, page int) error {
	_, e := s.invoke(ctx, nativeRequest{Op: "studyPDF", Source: source, Output: output, Page: page})
	return e
}

func (s services) StageClip(ctx context.Context, file *os.File, dir string) (string, error) {
	if err := ctx.Err(); err != nil {
		return "", err
	}
	path := filepath.Join(dir, "source"+filepath.Ext(file.Name()))
	// AVFoundation may decode in another process, where /dev/fd refers to a
	// different table. Clone the opened inode in the private temp directory.
	err := unix.Fclonefileat(int(file.Fd()), unix.AT_FDCWD, path, 0)
	runtime.KeepAlive(file)
	if err == nil {
		return path, nil
	}
	if !errors.Is(err, unix.ENOTSUP) && !errors.Is(err, unix.EXDEV) {
		return "", err
	}
	target, err := os.OpenFile(path, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
	if err != nil {
		return "", err
	}
	buf := make([]byte, 128<<10)
	for err = ctx.Err(); err == nil; err = ctx.Err() {
		var n int
		n, err = file.Read(buf)
		if n > 0 {
			if _, writeErr := target.Write(buf[:n]); writeErr != nil {
				err = writeErr
				break
			}
		}
		if err != nil {
			break
		}
	}
	closeErr := target.Close()
	if !errors.Is(err, io.EOF) {
		return "", err
	}
	return path, closeErr
}

func (s services) Duration(ctx context.Context, source string, video bool) (float64, error) {
	r, e := s.invoke(ctx, nativeRequest{Op: "duration", Source: source, Video: video})
	return r.Seconds, e
}

func (s services) Audio(ctx context.Context, source, output string, start, end float64) error {
	_, e := s.invoke(ctx, nativeRequest{Op: "audio", Source: source, Output: output, Start: start, End: end})
	return e
}

func (s services) Frame(ctx context.Context, source, output string, at float64) error {
	_, e := s.invoke(ctx, nativeRequest{Op: "frame", Source: source, Output: output, Start: at})
	return e
}

func (s services) acquireFolder(bookmark string) (string, func(), error) {
	r, e := s.invoke(context.Background(), nativeRequest{Op: "acquireFolder", Source: bookmark})
	if e != nil {
		return "", nil, e
	}
	return r.Path, func() { s.invoke(context.Background(), nativeRequest{Op: "releaseFolder", Source: r.Lease}) }, nil
}

type instance struct {
	cancel context.CancelFunc
	done   chan struct{}
	ready  bootstrap.Ready
	err    error
}

var lifecycle struct {
	sync.Mutex
	current *instance
}

func reply(value any) *C.char {
	b, _ := json.Marshal(value)
	return C.CString(string(b))
}

//export CoursiveStart
func CoursiveStart(libraryPath, dataPath *C.char, callback C.CoursiveService) *C.char {
	lifecycle.Lock()
	defer lifecycle.Unlock()
	if old := lifecycle.current; old != nil {
		select {
		case <-old.done:
			lifecycle.current = nil
		default:
			return reply(old.ready)
		}
	}
	lib, data := C.GoString(libraryPath), C.GoString(dataPath)
	if !filepath.IsAbs(lib) || !filepath.IsAbs(data) || callback == nil {
		return reply(map[string]string{"error": "invalid application directories or services"})
	}
	ctx, cancel := context.WithCancel(context.Background())
	inst := &instance{cancel: cancel, done: make(chan struct{})}
	ready := make(chan bootstrap.Ready, 1)
	native := services{callback}
	opts := bootstrap.Options{ExternalProcessReason: "iPadOS 不支持外部可执行来源插件", DataDir: data, Library: lib, Addr: "127.0.0.1:0", PDF: native, Media: native, AcquireFolder: native.acquireFolder}
	go func() {
		defer close(inst.done)
		defer cancel()
		inst.err = bootstrap.Run(ctx, opts, func(info bootstrap.Ready) { ready <- info })
	}()
	select {
	case info := <-ready:
		inst.ready = info
		lifecycle.current = inst
		return reply(info)
	case <-inst.done:
		if inst.err != nil {
			return reply(map[string]string{"error": inst.err.Error()})
		}
		return reply(map[string]string{"error": "daemon stopped during startup"})
	}
}

//export CoursiveStop
func CoursiveStop() {
	lifecycle.Lock()
	defer lifecycle.Unlock()
	if inst := lifecycle.current; inst != nil {
		inst.cancel()
		<-inst.done
		lifecycle.current = nil
	}
}

//export CoursiveHealthy
func CoursiveHealthy() C.int {
	lifecycle.Lock()
	defer lifecycle.Unlock()
	if inst := lifecycle.current; inst != nil {
		select {
		case <-inst.done:
		default:
			return 1
		}
	}
	return 0
}

func main() {}
