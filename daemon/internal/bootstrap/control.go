package bootstrap

import (
	"crypto/subtle"
	"encoding/json"
	"github.com/walkerkiller/coursive/daemon/internal/server"
	"github.com/walkerkiller/coursive/daemon/internal/upgrade"
	"net/http"
	"strings"
)

func respond(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(code)
	json.NewEncoder(w).Encode(v)
}

func (h *DaemonHost) snapshot() map[string]any {
	m := map[string]any{"version": server.Version, "library": h.location()}
	if g, done := h.slot.Acquire(); g != nil {
		defer done()
		m = g.server.HealthSnapshot()
	}
	s := h.status()
	m["libraryId"], m["epoch"], m["upgrade"] = s.LibraryID, s.Epoch, s
	return m
}

func (h *DaemonHost) handler() http.Handler {
	controls := http.NewServeMux()
	controls.HandleFunc("GET /api/upgrade/status", func(w http.ResponseWriter, r *http.Request) { respond(w, 200, h.status()) })
	controls.HandleFunc("GET /api/events", func(w http.ResponseWriter, r *http.Request) { server.StreamEvents(w, r, h.bus, h.snapshot) })
	controls.HandleFunc("POST /api/upgrade/preflight", h.action)
	controls.HandleFunc("POST /api/upgrade/start", h.action)
	controls.HandleFunc("POST /api/upgrade/{id}/quiesced", h.confirm)
	controls.HandleFunc("POST /api/upgrade/cleanup", h.action)
	controls.HandleFunc("GET /api/upgrade/location", h.showLocation)
	controls.HandleFunc("POST /api/upgrade/location", h.changeLocation)
	controls.HandleFunc("POST /api/upgrade/location/check", h.changeLocation)
	controls.HandleFunc("POST /api/upgrade/location/retry", h.changeLocation)
	controls.HandleFunc("DELETE /api/upgrade/location/previous", h.showLocation)
	owner := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		tok := strings.TrimPrefix(r.Header.Get("Authorization"), "Bearer ")
		if tok == "" && r.Method == "GET" {
			tok = r.URL.Query().Get("token")
		}
		if tok == "" || subtle.ConstantTimeCompare([]byte(tok), []byte(h.token)) != 1 {
			respond(w, 401, map[string]string{"error": "unauthorized"})
			return
		}
		controls.ServeHTTP(w, r)
	})
	mux := http.NewServeMux()
	mux.HandleFunc("GET /api/health", func(w http.ResponseWriter, r *http.Request) { respond(w, 200, h.snapshot()) })
	mux.Handle("/api/upgrade/", owner)
	mux.Handle("/api/events", owner)
	mux.Handle("/", &h.slot)
	return mux
}

func (h *DaemonHost) confirm(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Ready *bool `json:"ready"`
	}
	if r.ContentLength != 0 {
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1024)).Decode(&req); err != nil {
			respond(w, 400, map[string]string{"error": "invalid input"})
			return
		}
	}
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.ack == nil || h.state.Operation != r.PathValue("id") {
		respond(w, 409, map[string]string{"error": "操作已结束"})
		return
	}
	h.ack <- req.Ready == nil || *req.Ready
	h.ack = nil
	respond(w, 200, h.state)
}

func (h *DaemonHost) action(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Source    string `json:"source"`
		LibraryID string `json:"libraryId"`
		Epoch     uint64 `json:"epoch"`
		Confirm   bool   `json:"confirm"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 16384)).Decode(&req); err != nil {
		respond(w, 400, map[string]string{"error": "invalid input"})
		return
	}
	fail := func(e error) { respond(w, 409, map[string]string{"error": e.Error()}) }
	switch r.URL.Path {
	case "/api/upgrade/preflight":
		report, err := upgrade.Preflight(r.Context(), req.Source, h.location())
		if err != nil {
			fail(err)
			return
		}
		respond(w, 200, report)
	case "/api/upgrade/start":
		status, err := h.begin(req.Source)
		if err != nil {
			fail(err)
			return
		}
		respond(w, 202, status)
	case "/api/upgrade/cleanup":
		h.mu.Lock()
		s := h.state
		if !req.Confirm || !s.Verified || !s.Backup || s.State != "active" || req.LibraryID != s.LibraryID || req.Epoch != s.Epoch {
			h.mu.Unlock()
			respond(w, 409, map[string]string{"error": "请确认当前资料库和旧版备份"})
			return
		}
		h.state.State = "cleaning"
		h.mu.Unlock()
		err := upgrade.Cleanup(r.Context(), h.location(), s.LibraryID)
		h.set("upgrade", func(s *Status) {
			s.State = "active"
			if err == nil {
				s.Backup = false
				s.Repairs = nil
			}
		})
		if err != nil {
			fail(err)
			return
		}
		respond(w, 200, h.status())
	}
}

func (h *DaemonHost) showLocation(w http.ResponseWriter, r *http.Request) {
	if r.Method == http.MethodDelete {
		if err := h.forgetPrevious(r.Context()); err != nil {
			respond(w, 500, map[string]string{"error": err.Error()})
			return
		}
	}
	place, err := h.place(r.Context())
	if err != nil {
		respond(w, 500, map[string]string{"error": err.Error()})
		return
	}
	respond(w, 200, place)
}

func (h *DaemonHost) changeLocation(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Folder string `json:"folder"`
		// Default leaves a missing folder for the default one.
		Default bool `json:"default"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 16384)).Decode(&req); err != nil {
		respond(w, 400, map[string]string{"error": "invalid input"})
		return
	}
	var out any
	var err error
	code := 202
	switch {
	case strings.HasSuffix(r.URL.Path, "/check"):
		out, err = h.planMove(r.Context(), req.Folder)
		code = 200
	case strings.HasSuffix(r.URL.Path, "/retry"):
		out, err = h.reopen(req.Default)
	default:
		out, err = h.beginMove(r.Context(), req.Folder)
	}
	if err != nil {
		respond(w, 409, map[string]string{"error": err.Error()})
		return
	}
	respond(w, code, out)
}
