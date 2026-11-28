package canvasfiles

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"reflect"
	"strings"
)

// The active marker is published last. Migration retains the previous working
// file, and rollback retains the entire change history for branch recovery.
const Directory = "study-parts"
const LegacyFile = "study-canvas.json"
const marker = "study-storage.json"

type format struct {
	Version int    `json:"version"`
	Legacy  string `json:"legacy_sha256"`
}

func Active(board *os.Root) (bool, error) {
	b, e := readFile(board, marker, 4096)
	if errors.Is(e, os.ErrNotExist) {
		return false, nil
	}
	if e != nil {
		return false, e
	}
	var f format
	if json.Unmarshal(b, &f) != nil || f.Version != 1 || !validHash(f.Legacy) {
		return false, ErrInvalid
	}
	return true, nil
}

func partsRoot(board *os.Root) (*os.Root, error) {
	st, err := board.Lstat(Directory)
	if err != nil {
		return nil, err
	}
	if !st.IsDir() || st.Mode()&os.ModeSymlink != 0 {
		return nil, ErrInvalid
	}
	return board.OpenRoot(Directory)
}

func sameDocument(a, b []byte) bool {
	var left, right any
	parse := func(raw []byte, target *any) bool {
		d := json.NewDecoder(bytes.NewReader(raw))
		d.UseNumber()
		return d.Decode(target) == nil
	}
	return parse(a, &left) && parse(b, &right) && reflect.DeepEqual(left, right)
}

func Migrate(board *os.Root) (View, error) {
	active, e := Active(board)
	if e != nil {
		return View{}, e
	}
	if active {
		return Current(board)
	}
	raw, e := readFile(board, LegacyFile, DocumentLimit)
	if e != nil {
		return View{}, e
	}
	if e = board.Mkdir(Directory, 0700); e != nil && !errors.Is(e, os.ErrExist) {
		return View{}, e
	}
	r, e := partsRoot(board)
	if e != nil {
		return View{}, e
	}
	defer r.Close()
	base, e := ReadAt(r, "")
	if e != nil {
		return View{}, e
	}
	v, e := Save(r, base, raw)
	if e != nil {
		return View{}, e
	}
	if !sameDocument(raw, v.Document) {
		return View{}, fmt.Errorf("%w: canvas round trip", ErrInvalid)
	}
	live, e := readFile(board, LegacyFile, DocumentLimit)
	if e != nil || !bytes.Equal(raw, live) {
		return View{}, errors.Join(ErrConflict, e)
	}
	m, _ := json.Marshal(format{Version: 1, Legacy: digest(raw)})
	if e = publish(board, marker, m); e != nil {
		return View{}, e
	}
	return v, nil
}

// A directory sync may deliver the activation marker before the first complete
// revision. Keep the authenticated legacy snapshot readable during that gap.
func Current(board *os.Root) (View, error) {
	r, err := partsRoot(board)
	if err == nil {
		defer r.Close()
		v, readErr := ReadAt(r, "")
		if readErr == nil && v.Document != nil {
			return v, nil
		}
		if readErr != nil && !errors.Is(readErr, ErrIncomplete) {
			return View{}, readErr
		}
	} else if !errors.Is(err, os.ErrNotExist) {
		return View{}, err
	}
	data, err := readFile(board, marker, 4096)
	if err != nil {
		return View{}, err
	}
	var m format
	if json.Unmarshal(data, &m) != nil || m.Version != 1 || !validHash(m.Legacy) {
		return View{}, ErrInvalid
	}
	legacy, err := readFile(board, LegacyFile, DocumentLimit)
	if err != nil || digest(legacy) != m.Legacy {
		return View{}, ErrIncomplete
	}
	return View{Document: legacy, Token: "pending-" + m.Legacy, Incomplete: true}, nil
}

func SaveCurrent(board *os.Root, token string, raw []byte) (View, error) {
	if strings.HasPrefix(token, "pending-") {
		return View{}, ErrIncomplete
	}
	r, err := partsRoot(board)
	if errors.Is(err, os.ErrNotExist) {
		return View{}, ErrIncomplete
	}
	if err != nil {
		return View{}, err
	}
	defer r.Close()
	return Save(r, View{Token: token}, raw)
}

func Export(board *os.Root, revision string) (View, error) {
	r, e := partsRoot(board)
	if e != nil {
		return View{}, e
	}
	defer r.Close()
	return ReadAt(r, revision)
}

func Rollback(board *os.Root) (View, error) {
	active, e := Active(board)
	if e != nil {
		return View{}, e
	}
	if !active {
		return View{}, fmt.Errorf("%w: canvas already uses the portable document", ErrInvalid)
	}
	v, e := Current(board)
	if e != nil {
		return View{}, e
	}
	if v.Incomplete {
		return View{}, ErrIncomplete
	}
	data, e := readFile(board, marker, 4096)
	if e != nil {
		return View{}, e
	}
	var f format
	if e = json.Unmarshal(data, &f); e != nil {
		return View{}, e
	}
	raw, e := readFile(board, LegacyFile, DocumentLimit)
	if e != nil {
		return View{}, e
	}
	// Preserve changes made by an older installation during the migration.
	// A crash after the rename can retry the same complete export.
	if !bytes.Equal(raw, v.Document) {
		if e = publish(board, "study-recovery/"+digest(raw)+".json", raw); e != nil {
			return View{}, e
		}
	}
	for _, head := range v.Heads {
		if len(v.Heads) == 1 {
			break
		}
		branch, e := Export(board, head)
		if e != nil {
			return View{}, e
		}
		if e = publish(board, "study-recovery/"+head+".json", branch.Document); e != nil {
			return View{}, e
		}
	}
	if e = publish(board, ".rollback-"+v.Token+".tmp", v.Document); e != nil {
		return View{}, e
	}
	if e = board.Rename(".rollback-"+v.Token+".tmp", LegacyFile); e != nil {
		return View{}, e
	}
	if e = board.Remove(marker); e != nil {
		return View{}, e
	}
	return v, nil
}
