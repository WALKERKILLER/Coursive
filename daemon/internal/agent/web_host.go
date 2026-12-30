package agent

import (
	"crypto/rand"
	"crypto/subtle"
	"encoding/json"
	"io/fs"
	"net/http"
	"path"
	"strings"
)

type WebHost struct {
	ScheduledToken        string
	SettingsKey, AssetKey string
	Grants                *ProviderGrants
	*WebTransport
	Storage *HostStorage
	Assets  fs.FS
}

func (h *WebHost) authorized(r *http.Request) bool {
	return h.HostKey != "" && subtle.ConstantTimeCompare([]byte(r.Header.Get("X-Coursive-Host-Key")), []byte(h.HostKey)) == 1 && (r.Header.Get("Origin") == "" || r.Header.Get("Origin") == h.Origin)
}
func (h *WebHost) Handler() http.Handler {
	cookieKey := rand.Text()
	mux := http.NewServeMux()
	mux.HandleFunc("POST /_ipad/provider", h.fetch)
	mux.HandleFunc("GET /_ipad/connect", h.Connect)
	mux.HandleFunc("GET /_ipad/assets/{name}", func(w http.ResponseWriter, r *http.Request) {
		name := r.PathValue("name")
		cookie, _ := r.Cookie("coursive-assets")
		if name == "host.html" && h.AssetKey != "" && subtle.ConstantTimeCompare([]byte(r.Header.Get("X-Coursive-Assets")), []byte(h.AssetKey)) == 1 {
			http.SetCookie(w, &http.Cookie{
				Name: "coursive-assets", Value: cookieKey, Path: "/_ipad/assets/",
				HttpOnly: true, SameSite: http.SameSiteStrictMode,
				Secure: r.TLS != nil || strings.HasPrefix(h.Origin, "https://"),
			})
		} else if cookie == nil || subtle.ConstantTimeCompare([]byte(cookie.Value), []byte(cookieKey)) != 1 {
			http.NotFound(w, r)
			return
		}
		if name != path.Base(name) || !(name == "host.html" || name == "view.js" || name == "ios-host.bundle.js" || name == "quickjs.wasm" || name == "codemode-worker.js") {
			http.NotFound(w, r)
			return
		}
		w.Header().Set("Content-Security-Policy", "default-src 'none'; script-src 'self' 'wasm-unsafe-eval'; worker-src 'self'; connect-src 'self' "+strings.Replace(h.Origin, "http:", "ws:", 1)+"; frame-ancestors 'none'; base-uri 'none'; form-action 'none'")
		w.Header().Set("Cross-Origin-Opener-Policy", "same-origin")
		w.Header().Set("Cross-Origin-Embedder-Policy", "require-corp")
		w.Header().Set("Referrer-Policy", "no-referrer")
		w.Header().Set("X-Content-Type-Options", "nosniff")
		w.Header().Set("Cache-Control", "no-store")
		http.ServeFileFS(w, r, h.Assets, name)
	})
	mux.HandleFunc("POST /_ipad/fs", func(w http.ResponseWriter, r *http.Request) {
		if !h.authorized(r) {
			http.Error(w, "forbidden", 403)
			return
		}
		var q fileRequest
		if json.NewDecoder(http.MaxBytesReader(w, r.Body, 23<<20)).Decode(&q) != nil {
			http.Error(w, "invalid storage request", 400)
			return
		}
		value, err := h.Storage.apply(q)
		w.Header().Set("Content-Type", "application/json")
		w.Header().Set("Cache-Control", "no-store")
		if err != nil {
			w.WriteHeader(400)
			json.NewEncoder(w).Encode(map[string]string{"code": fileCode(err)})
			return
		}
		json.NewEncoder(w).Encode(value)
	})
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		scheme := "http://"
		if r.TLS != nil {
			scheme = "https://"
		}
		if scheme+r.Host != h.Origin {
			http.Error(w, "forbidden", 403)
			return
		}
		mux.ServeHTTP(w, r)
	})
}
