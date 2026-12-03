package server

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"net/url"
	"path/filepath"
	"strings"
	"testing"

	"github.com/walkerkiller/coursive/daemon/internal/agent"
	"github.com/walkerkiller/coursive/daemon/internal/events"
	"github.com/walkerkiller/coursive/daemon/internal/library"
	"github.com/walkerkiller/coursive/daemon/internal/store"
)

func TestCanvasBundleRoutesExportAndImport(t *testing.T) {
	root := t.TempDir()
	st, err := store.Open(filepath.Join(root, "library.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { st.Close() })
	lib, err := library.Open(root, st)
	if err != nil {
		t.Fatal(err)
	}
	h := (&Server{Token: "fixture", St: st, Lib: lib, Bus: events.New(), Agent: &agent.Supervisor{}}).Handler()
	send := func(method, path, body string) *httptest.ResponseRecorder {
		r := httptest.NewRequest(method, path, strings.NewReader(body))
		r.Header.Set("Authorization", "Bearer fixture")
		w := httptest.NewRecorder()
		h.ServeHTTP(w, r)
		return w
	}
	nb, err := lib.CreateCanvas(context.Background(), "复习 A", nil)
	if err != nil {
		t.Fatal(err)
	}
	w := send("GET", "/api/canvases/"+url.PathEscape(nb.ID)+"/bundle", "")
	if w.Code != 200 || w.Header().Get("Content-Type") != "application/zip" || !strings.Contains(w.Header().Get("Content-Disposition"), url.PathEscape("复习 A.coursive")) {
		t.Fatal(w.Code, w.Header(), w.Body.String())
	}
	got := send("POST", "/api/canvases/import-bundle", w.Body.String())
	var s library.CanvasSummary
	if got.Code != 200 || json.Unmarshal(got.Body.Bytes(), &s) != nil || s.Title != "复习 A" || s.ID == nb.ID {
		t.Fatal(got.Code, got.Body.String())
	}
	if w = send("GET", "/api/canvases/nb:missing/bundle", ""); w.Code != http.StatusBadRequest {
		t.Fatal(w.Code, w.Body.String())
	}
	if w = send("POST", "/api/canvases/import-bundle", "not a zip"); w.Code != http.StatusBadRequest {
		t.Fatal(w.Code, w.Body.String())
	}
}
