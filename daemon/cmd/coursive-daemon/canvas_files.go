package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"

	"github.com/walkerkiller/coursive/daemon/internal/canvasfiles"
)

// The caller supplies a specific local board directory. Export writes stdout
// so the tool can recover a branch without modifying the live library.
func canvasFiles(args []string) error {
	if len(args) < 2 || len(args) > 3 || len(args) == 3 && args[0] != "export" {
		return errors.New("usage: canvas-files <heads|export|verify> BOARD_DIR [REVISION]")
	}
	if args[0] == "verify" {
		return verifyCanvas(args[1])
	}
	board, e := os.OpenRoot(args[1])
	if e != nil {
		return e
	}
	defer board.Close()
	var v canvasfiles.View
	switch args[0] {
	case "heads":
		v, e = canvasfiles.Current(board)
	case "export":
		id := ""
		if len(args) > 2 {
			id = args[2]
		}
		v, e = canvasfiles.Export(board, id)
		if e != nil {
			return e
		}
		_, e = os.Stdout.Write(v.Document)
		return e
	default:
		return fmt.Errorf("unknown canvas file operation %q", args[0])
	}
	if e != nil {
		return e
	}
	return json.NewEncoder(os.Stdout).Encode(struct {
		Heads      []string `json:"heads"`
		Incomplete bool     `json:"incomplete"`
	}{v.Heads, v.Incomplete})
}

// The report goes into bug reports, so an error names the problem without the
// path it happened at.
func verifyCanvas(dir string) error {
	audit, err := func() (canvasfiles.Audit, error) {
		board, err := os.OpenRoot(dir)
		if err != nil {
			return canvasfiles.Audit{}, err
		}
		defer board.Close()
		return canvasfiles.Verify(board)
	}()
	var file *os.PathError
	if errors.As(err, &file) {
		return fmt.Errorf("cannot read the canvas files: %w", file.Err)
	}
	if err != nil {
		return err
	}
	if err = json.NewEncoder(os.Stdout).Encode(audit); err != nil {
		return err
	}
	if !audit.Valid() {
		return errors.New("the canvas history is not valid")
	}
	return nil
}
