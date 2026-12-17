package canvas

import (
	"os"
)

func ReadCanvasJSON(root *os.Root, rel string, limit int64) ([]byte, error) {
	st, err := root.Lstat(rel)
	if err != nil {
		return nil, err
	}
	if !st.Mode().IsRegular() {
		return nil, ErrStudyInvalid
	}
	if st.Size() > limit {
		return nil, ErrStudyLimit
	}
	return root.ReadFile(rel)
}
