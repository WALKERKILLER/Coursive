package server

import (
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestRetiredConflictRoutesAreUnavailable(t *testing.T) {
	s := folderIntegratedServer(t, t.TempDir())
	for _, path := range []string{"/api/sync/folder/conflicts", "/api/sync/folder/conflicts/sample/resolve"} {
		req := httptest.NewRequest(http.MethodGet, path, nil)
		req.RemoteAddr = "127.0.0.1:1"
		req.Host = "127.0.0.1:1234"
		req.Header.Set("Authorization", "Bearer "+s.Token)
		w := httptest.NewRecorder()
		s.Handler().ServeHTTP(w, req)
		if w.Code != 404 && w.Code != 405 {
			t.Fatal(path, w.Code)
		}
	}
}
