package canvas

import (
	"context"
	"fmt"
	"os"
	"path"
)

func FileChanged(rel string) error {
	return fmt.Errorf("%w：资料已变化，请重新读取后再试（%s）", ErrStudyConflict, rel)
}

func CourseFileOpen(root *os.Root, rel string) (*os.File, error) {
	if err := CheckedStudyDir(root, path.Dir(rel), false); err != nil {
		return nil, err
	}
	return OpenRootedRegularFile(root, rel)
}

type CourseFileReader struct {
	Ctx  context.Context
	File *os.File
}

func (r CourseFileReader) Read(p []byte) (int, error) {
	if err := r.Ctx.Err(); err != nil {
		return 0, err
	}
	return r.File.Read(p)
}
