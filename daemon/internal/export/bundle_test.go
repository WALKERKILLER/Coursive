package export

import (
	"bytes"
	"io"
	"strconv"
	"testing"
)

func TestBundleRejectsExcessEntriesBeforeWriting(t *testing.T) {
	metadata := make(map[string][]byte)
	files := make(map[string]func() (io.ReadCloser, error))
	for i := 0; i <= 100_000; i++ {
		name := strconv.Itoa(i)
		metadata[name] = nil
		files[name] = nil
	}
	for _, useMetadata := range []bool{true, false} {
		var dst bytes.Buffer
		var err error
		if useMetadata {
			_, err = writeBundle(t.Context(), &dst, "test", "", metadata, nil)
		} else {
			_, err = writeBundle(t.Context(), &dst, "test", "", nil, files)
		}
		if err == nil || err.Error() != "bundle entry limit exceeded" || dst.Len() != 0 {
			t.Fatalf("metadata=%v: wrote %d bytes, %v", useMetadata, dst.Len(), err)
		}
	}
}
