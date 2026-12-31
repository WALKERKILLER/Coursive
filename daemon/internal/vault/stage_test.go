package vault

import (
	"bytes"
	"io"
	"os"
	"testing"
)

// Another device publishes a file by replacing it. A reader gets one whole
// version, and never hears that the file is invalid.
func TestOpenFileWhileItIsReplaced(t *testing.T) {
	root, err := os.OpenRoot(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer root.Close()
	version := func(i int) []byte { return bytes.Repeat([]byte{byte(i)}, 512) }
	if err := Publish(root, "shared", version(0)); err != nil {
		t.Fatal(err)
	}
	stop, stopped := make(chan struct{}), make(chan error, 1)
	go func() {
		for i := 1; ; i++ {
			select {
			case <-stop:
				stopped <- nil
				return
			default:
			}
			if err := root.WriteFile("next", version(i), 0o600); err != nil {
				stopped <- err
				return
			}
			if err := root.Rename("next", "shared"); err != nil {
				stopped <- err
				return
			}
		}
	}()
	for range 20_000 {
		f, err := OpenFile(root, "shared")
		if err != nil {
			t.Error(err)
			break
		}
		b, err := io.ReadAll(f)
		f.Close()
		if err != nil || len(b) != 512 || !bytes.Equal(b, bytes.Repeat(b[:1], 512)) {
			t.Errorf("read a mixed version of %d bytes: %v", len(b), err)
			break
		}
	}
	close(stop)
	if err := <-stopped; err != nil {
		t.Fatal(err)
	}
}
