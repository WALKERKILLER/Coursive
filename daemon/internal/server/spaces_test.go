package server

import (
	"net/http/httptest"
	"os"
	"testing"
)

func TestSpacesGETDoesNotCreateOwnership(t *testing.T) {
	s := folderIntegratedServer(t, t.TempDir())
	h := s.Handler()
	get := func(want int) {
		t.Helper()
		r := httptest.NewRequest("GET", "/api/spaces", nil)
		r.Header.Set("Authorization", "Bearer "+s.Token)
		w := httptest.NewRecorder()
		h.ServeHTTP(w, r)
		if w.Code != want {
			t.Fatalf("%d: %s", w.Code, w.Body.String())
		}
	}
	get(200)
	if _, e := os.Stat(s.Lib.Abs("spaces")); !os.IsNotExist(e) {
		t.Fatalf("GET created directory: %v", e)
	}
	if e := os.Mkdir(s.Lib.Abs("spaces"), 0700); e != nil {
		t.Fatal(e)
	}
	get(200)
	file := s.Lib.Abs("spaces/ownership.json")
	if _, e := os.Stat(file); !os.IsNotExist(e) {
		t.Fatal(e)
	}
	if e := os.WriteFile(file, []byte("{"), 0600); e != nil {
		t.Fatal(e)
	}
	get(422)
}
