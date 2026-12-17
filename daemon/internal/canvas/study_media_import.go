package canvas

import (
	"image"
	_ "image/gif"
	_ "image/jpeg"
	_ "image/png"
	"io"
	"os"
	"path/filepath"
	"strings"

	_ "golang.org/x/image/webp"
)

// Whole recordings are streamed straight into the canvas's asset directory.
// Documents that need rendering retain their smaller parser budget.
func StudyUploadLimit(name string) int64 {
	switch strings.ToLower(filepath.Ext(name)) {
	case ".mp4", ".mov", ".m4v", ".webm", ".mkv", ".m4a", ".wav", ".ogg", ".mp3":
		return 8 << 30
	default:
		return StudyAssetLimit
	}
}

func ImageReadingSize(path string) (float64, float64) {
	f, err := os.Open(path)
	if err != nil {
		return 600, 400
	}
	defer f.Close()
	cfg, _, err := image.DecodeConfig(io.LimitReader(f, 1<<20))
	if err != nil || cfg.Width < 1 || cfg.Height < 1 {
		return 600, 400
	}
	height := 600 * float64(cfg.Height) / float64(cfg.Width)
	return 600, max(240, min(900, height)) + 36
}
