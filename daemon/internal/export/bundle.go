package export

import (
	"bytes"
	"context"
	"errors"
	"io"
	"sort"

	"github.com/walkerkiller/coursive/daemon/internal/canvasfiles"
)

const maxBundleEntries = 100_000

func writeBundle(ctx context.Context, w io.Writer, title, mode string, metadata map[string][]byte, files map[string]func() (io.ReadCloser, error)) (string, error) {
	if len(metadata) < 0 || len(files) < 0 || len(metadata) > maxBundleEntries || len(files) > maxBundleEntries {
		return "", errors.New("bundle entry limit exceeded")
	}
	totalCap := len(metadata) + len(files)
	var err error
	bundle := canvasfiles.NewBundleWriter(w, title, mode)
	names := make([]string, 0, totalCap)
	for name := range metadata {
		names = append(names, name)
	}
	for name := range files {
		if _, ok := metadata[name]; !ok {
			names = append(names, name)
		}
	}
	sort.Strings(names)
	for _, name := range names {
		if err := ctx.Err(); err != nil {
			return "", err
		}
		if data, ok := metadata[name]; ok {
			if err = bundle.Add(name, bytes.NewReader(data)); err != nil {
				return "", err
			}
			continue
		}
		f, err := files[name]()
		if err != nil {
			return "", err
		}
		err = bundle.Add(name, f)
		f.Close()
		if err != nil {
			return "", err
		}
	}
	return title, bundle.Finish()
}
