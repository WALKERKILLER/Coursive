package agent

import (
	"bytes"
	"encoding/json"
	"net/http"
	"strings"
	"time"
)

// Only packaged provider origins and explicitly configured model endpoints
// can receive requests. The host credential stays on this loopback request.
func (h *WebHost) fetch(w http.ResponseWriter, r *http.Request) {
	if !h.authorized(r) {
		http.Error(w, "forbidden", 403)
		return
	}
	var envelope struct {
		URL, Method string
		Headers     map[string]string
		Body        []byte
	}
	if json.NewDecoder(http.MaxBytesReader(w, r.Body, 32<<20)).Decode(&envelope) != nil {
		http.Error(w, "invalid provider request", 400)
		return
	}
	dest, err := providerURL(envelope.URL)
	if err != nil || (envelope.Method != "GET" && envelope.Method != "POST" && envelope.Method != "HEAD") {
		http.Error(w, "invalid provider request", 400)
		return
	}
	if modelOrigin(dest) == h.Origin {
		http.Error(w, "invalid provider origin", 403)
		return
	}
	headers := make(http.Header)
	for k, v := range envelope.Headers {
		headers.Set(k, v)
	}
	query := dest.Query()
	type credential struct{ header, prefix string }
	var cred credential
	reference := query.Get("key")
	for _, c := range []credential{{"Authorization", "Bearer "}, {"X-Api-Key", ""}, {"X-Goog-Api-Key", ""}} {
		if value := headers.Get(c.header); value != "" {
			if reference != "" || !strings.HasPrefix(value, c.prefix) {
				http.Error(w, "invalid model credential", 403)
				return
			}
			cred = c
			reference = strings.TrimPrefix(value, c.prefix)
		}
	}
	grant, ok := h.Grants.lookup(reference, envelope.Method, dest)
	catalog := dest.String() == "https://models.dev/api.json" && envelope.Method == "GET" && reference == ""
	if (!ok && !catalog) || (envelope.Method != "POST" && len(envelope.Body) != 0) {
		http.Error(w, "请在设置中重新保存该模型服务的地址和密钥", 403)
		return
	}
	if query.Has("key") {
		query.Del("key")
		if grant.Secret != "" {
			query.Set("key", grant.Secret)
		}
		dest.RawQuery = query.Encode()
	}
	req, err := http.NewRequestWithContext(r.Context(), envelope.Method, dest.String(), bytes.NewReader(envelope.Body))
	if err != nil {
		http.Error(w, "invalid provider request", 400)
		return
	}
	for _, k := range []string{"Accept", "Content-Type", "Anthropic-Version", "Anthropic-Beta", "OpenAI-Beta", "X-Goog-Api-Client"} {
		if v := headers.Get(k); v != "" && !catalog {
			req.Header.Set(k, v)
		}
	}
	if cred.header != "" && grant.Secret != "" {
		req.Header.Set(cred.header, cred.prefix+grant.Secret)
	}
	for k, v := range grant.Headers {
		req.Header.Set(k, v)
	}
	client := &http.Client{Timeout: 15 * time.Minute, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	resp, err := client.Do(req)
	if err != nil {
		http.Error(w, "model provider connection failed", 502)
		return
	}
	defer resp.Body.Close()
	for _, key := range []string{"Content-Type", "Retry-After", "X-Request-ID", "Request-ID"} {
		if value := resp.Header.Get(key); value != "" {
			w.Header().Set(key, value)
		}
	}
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(resp.StatusCode)
	controller := http.NewResponseController(w)
	controller.Flush()
	buf := make([]byte, 32<<10)
	for {
		n, err := resp.Body.Read(buf)
		if n > 0 {
			if _, writeErr := w.Write(buf[:n]); writeErr != nil {
				return
			}
			controller.Flush()
		}
		if err != nil {
			return
		}
	}
}
