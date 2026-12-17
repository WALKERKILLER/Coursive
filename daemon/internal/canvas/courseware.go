package canvas

import (
	"context"
	"io"
	"os"
)

// pageIndex maps MinerU content blocks to their zero-based pages.
type PageIndex []struct {
	Type string `json:"type"`
	Text string `json:"text"`
	Img  string `json:"img_path"`
	Page int    `json:"page_idx"`
}

// A zero limit reads the entire file.
func ReadMaterialBytes(ctx context.Context, f *os.File, limit int64) ([]byte, error) {
	reader := CourseFileReader{Ctx: ctx, File: f}
	if limit == 0 {
		return io.ReadAll(reader)
	}
	st, err := f.Stat()
	if err != nil {
		return nil, err
	}
	if st.Size() > limit {
		return nil, ErrStudyLimit
	}
	b, err := io.ReadAll(io.LimitReader(reader, limit+1))
	if err == nil && int64(len(b)) > limit {
		return nil, ErrStudyLimit
	}
	return b, err
}
