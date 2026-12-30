package canvas

import (
	"context"
	"os"
)

// NativeMedia works on local sources. End zero selects the remainder of the asset.
// RequireVideo rejects audio-only files when enrolling a video lecture.
type NativeMedia interface {
	// StageClip gives the platform decoder a private pathname for a checked open
	// file. The caller removes the whole temporary directory after publication.
	StageClip(context.Context, *os.File, string) (string, error)
	Duration(ctx context.Context, source string, requireVideo bool) (float64, error)
	Audio(ctx context.Context, source, output string, start, end float64) error
	Frame(ctx context.Context, source, output string, at float64) error
}
