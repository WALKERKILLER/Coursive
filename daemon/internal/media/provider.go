// Package media defines the native operations needed by the library and ASR.
package media

import (
	"context"
	"os"
)

// MediaProvider works on local sources. End zero selects the remainder of the asset.
// RequireVideo rejects audio-only files when enrolling a video lecture.
type MediaProvider interface {
	// StageClip gives the platform decoder a private pathname for a checked open
	// file. The caller removes the whole temporary directory after publication.
	StageClip(context.Context, *os.File, string) (string, error)
	Duration(ctx context.Context, source string, requireVideo bool) (float64, error)
	Audio(ctx context.Context, source, output string, start, end float64) error
	Frame(ctx context.Context, source, output string, at float64) error
}
