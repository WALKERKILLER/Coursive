package datasync

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestAttachmentScopeAndGrace(t *testing.T) {
	r := Roots{Library: t.TempDir(), Data: t.TempDir()}
	hash := strings.Repeat("a", 64)
	p := filepath.Join(r.Data, blobs, "aa", hash)
	must := func(e error) {
		t.Helper()
		if e != nil {
			t.Fatal(e)
		}
	}
	must(os.MkdirAll(filepath.Dir(p), 0700))
	must(os.WriteFile(p, []byte("x"), 0600))
	must(os.Truncate(p, 20<<20+1))
	files, e := r.ScanData()
	must(e)
	if len(files) != 0 {
		t.Fatal(files)
	}
	must(os.Truncate(p, 20<<20))
	files, e = r.ScanData()
	must(e)
	if len(files) != 1 {
		t.Fatal(files)
	}
	if _, ok := r.Abs("data/" + blobs + "ab/" + hash); ok {
		t.Fatal("mismatched prefix")
	}
	now := time.Now()
	scan := func(days int) { must(r.collectAttachments(now.Add(time.Duration(days) * 24 * time.Hour))) }
	scan(0)
	_, e = r.AttachmentDraft("chat", []byte(`[{"sha256":"`+hash+`"}]`))
	must(e)
	scan(8)
	_, e = r.AttachmentDraft("chat", []byte("[]"))
	must(e)
	log := filepath.Join(r.Data, "agent/sessions/log.jsonl")
	must(os.MkdirAll(filepath.Dir(log), 0700))
	must(os.WriteFile(log, []byte(`{"inactive":[{"sha256":"`+hash+`"}]}`), 0600))
	scan(9)
	scan(17)
	must(os.Remove(log))
	scan(18)
	scan(24)
	_, e = os.Stat(p)
	must(e)
	must(os.WriteFile(log, []byte("{"), 0600))
	if r.collectAttachments(now.Add(26*24*time.Hour)) == nil {
		t.Fatal("partial log accepted")
	}
	_, e = os.Stat(p)
	must(e)
	must(os.Remove(log))
	scan(27)
	if _, e = os.Stat(p); !os.IsNotExist(e) {
		t.Fatal(e)
	}
}
