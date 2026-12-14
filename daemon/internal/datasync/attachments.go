package datasync

import (
	"bufio"
	"bytes"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/filecommit"
)

const pool = "agent/attachments/"
const blobs = pool + "blobs/"

var digestName = regexp.MustCompile("^[a-f0-9]{64}$")
var digestToken = regexp.MustCompile("[a-f0-9]{64}")
var shardName = regexp.MustCompile("^[a-f0-9]{2}$")

func validAttachmentPath(rel string) bool {
	suffix, ok := strings.CutPrefix(rel, blobs)
	if !ok {
		return false
	}
	prefix, id, ok := strings.Cut(suffix, "/")
	return ok && digestName.MatchString(id) && prefix == id[:2]
}

// Drafts and the orphan clock are device-local. Only immutable blobs travel.
func (r Roots) AttachmentDraft(thread string, next []byte) (json.RawMessage, error) {
	if thread == "" || len(thread) > 512 {
		return nil, fs.ErrInvalid
	}
	dir := filepath.Join(r.Data, pool, "drafts")
	if err := safeWorkingPath(dir, r.Data); err != nil {
		return nil, err
	}
	if err := os.MkdirAll(dir, 0700); err != nil {
		return nil, err
	}
	root, err := os.OpenRoot(dir)
	if err != nil {
		return nil, err
	}
	defer root.Close()
	name := fmt.Sprintf("%x.json", sha256.Sum256([]byte(thread)))
	if next != nil {
		return next, filecommit.PrivateBytes(root, name, next)
	}
	if err = safeWorkingPath(filepath.Join(dir, name), r.Data); err != nil {
		return nil, err
	}
	b, err := root.ReadFile(name)
	if errors.Is(err, os.ErrNotExist) {
		return json.RawMessage("[]"), nil
	}
	if err != nil || len(b) > 65536 || !json.Valid(b) {
		return nil, fs.ErrInvalid
	}
	return b, nil
}

// Start the grace period at the first complete, unreferenced observation.
// Include inactive branches and keep ambiguous matches. An unreadable log
// or draft aborts the entire sweep. Never walk or unlink library originals.
func (r Roots) collectAttachments(now time.Time) error {
	base := filepath.Join(r.Data, pool)
	if err := safeWorkingPath(base, r.Data); err != nil {
		return err
	}
	root, err := os.OpenRoot(base)
	if err != nil {
		return err
	}
	defer root.Close()
	used := map[string]bool{}
	for _, rel := range []string{"agent/sessions", "agent/bot", pool + "drafts"} {
		dir := filepath.Join(r.Data, rel)
		if err := safeWorkingPath(dir, r.Data); err != nil {
			return err
		}
		err = filepath.WalkDir(dir, func(p string, d fs.DirEntry, e error) error {
			if p == dir && errors.Is(e, os.ErrNotExist) {
				return nil
			}
			if e != nil {
				return e
			}
			if d.IsDir() {
				return nil
			}
			if !d.Type().IsRegular() {
				return fs.ErrInvalid
			}
			if !strings.HasSuffix(p, ".jsonl") && !strings.HasSuffix(p, ".json") {
				return nil
			}
			f, e := os.Open(p)
			if e != nil {
				return e
			}
			defer f.Close()
			scan := bufio.NewScanner(f)
			scan.Buffer(nil, 32<<20)
			for scan.Scan() {
				line := bytes.TrimSpace(scan.Bytes())
				if strings.HasSuffix(p, ".jsonl") && len(line) > 0 && !json.Valid(line) {
					return fs.ErrInvalid
				}
				for _, id := range digestToken.FindAllString(string(line), -1) {
					used[id] = true
				}
			}
			return scan.Err()
		})
		if err != nil {
			return err
		}
	}
	old := map[string]int64{}
	if b, e := root.ReadFile(".orphans.json"); e == nil {
		if json.Unmarshal(b, &old) != nil {
			return fs.ErrInvalid
		}
	} else if !errors.Is(e, fs.ErrNotExist) {
		return e
	}
	next := map[string]int64{}
	err = fs.WalkDir(root.FS(), "blobs", func(p string, d fs.DirEntry, e error) error {
		if e != nil {
			return e
		}
		if d.IsDir() || !d.Type().IsRegular() || !validAttachmentPath(pool+p) || used[d.Name()] {
			return nil
		}
		st, e := d.Info()
		if e != nil {
			return e
		}
		first, seen := old[d.Name()]
		if !seen || first <= 0 || first > now.Unix() || st.ModTime().Unix() > first {
			first = now.Unix()
		}
		if now.Sub(time.Unix(first, 0)) >= 7*24*time.Hour {
			return root.Remove(p)
		}
		next[d.Name()] = first
		return nil
	})
	if err != nil {
		return err
	}
	b, _ := json.Marshal(next)
	return filecommit.PrivateBytes(root, ".orphans.json", b)
}
