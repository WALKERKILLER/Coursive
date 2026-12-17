package datasync

import (
	"github.com/walkerkiller/coursive/daemon/internal/spaces"
	"os"
	"testing"
)

const testLineage = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
const testSpace = "spaces/0f32fd943036c9edd73e41a3722f676bc84a00fe147da2edecd3f64d519a5d0f/"
const testContent = testSpace + "materials/"
const testBoard = testSpace + "canvases/22d5b7482c56c145b4170b278993f07a5e04a97f97f31ad4a3c88fb67bca4408"

func initSpace(t *testing.T, root string) {
	t.Helper()
	d, e := os.OpenRoot(root)
	if e != nil {
		t.Fatal(e)
	}
	defer d.Close()
	c, e := spaces.InitializeWithID(d, testLineage)
	if e != nil {
		t.Fatal(e)
	}
	if c.Snapshot().Personal().Dir()+"/" != testSpace {
		t.Fatal("fixture identity")
	}
}
func writeTestBoard(t *testing.T, root string) {
	t.Helper()
	d, e := os.OpenRoot(root)
	if e != nil {
		t.Fatal(e)
	}
	defer d.Close()
	f := spaces.Format{Version: 5, LibraryID: testLineage}
	c := f.NewCanvas(f.NewSpace("personal", ""), "test-board", "Reader")
	if e = spaces.Write(d, testBoard+"/canvas.json", c); e != nil {
		t.Fatal(e)
	}
}
