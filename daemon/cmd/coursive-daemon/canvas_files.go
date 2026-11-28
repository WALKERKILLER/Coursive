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
		return errors.New("usage: canvas-files <split|heads|export|rollback> BOARD_DIR [REVISION]")
	}
	board, e := os.OpenRoot(args[1])
	if e != nil {
		return e
	}
	defer board.Close()
	var v canvasfiles.View
	switch args[0] {
	case "split":
		v, e = canvasfiles.Migrate(board)
	case "heads":
		v, e = canvasfiles.Current(board)
	case "rollback":
		v, e = canvasfiles.Rollback(board)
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
