package agent

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"testing/fstest"

	"github.com/walkerkiller/coursive/daemon/internal/vault"
)

func TestProviderGrantRequiresNativeSettingsAndMatchingOrigin(t *testing.T) {
	data := t.TempDir()
	old := vault.KeyPath
	vault.KeyPath = filepath.Join(data, "seal.key")
	t.Cleanup(func() { vault.KeyPath = old })
	assets := fstest.MapFS{"provider-origins.json": {Data: []byte(`{"builtin":["https://builtin.example"]}`)}}
	grants, err := OpenProviderGrants(data, assets)
	if err != nil {
		t.Fatal(err)
	}
	host := &WebHost{WebTransport: &WebTransport{Origin: "http://127.0.0.1:12345", HostKey: "worker"}, SettingsKey: "native", Grants: grants}
	r := httptest.NewRequest("PUT", "/agent/providers/sample", strings.NewReader("{}"))
	r.Header.Set("X-Coursive-Host-Key", "worker")
	w := httptest.NewRecorder()
	host.ServeHTTP(w, r)
	if w.Code != 403 {
		t.Fatal("untrusted settings accepted", w.Code)
	}
	form := map[string]json.RawMessage{"base_url": json.RawMessage(`"https://model.example/v1"`), "api_key": json.RawMessage(`"fixture-secret-1234"`), "headers": json.RawMessage(`{"X-Example":"fixture-header"}`)}
	grant, err := host.prepareGrant("sample", form, false, true)
	if err != nil {
		t.Fatal(err)
	}
	worker, _ := json.Marshal(form)
	if bytes.Contains(worker, []byte("fixture-")) || rawString(form, "api_key") != grant.Reference {
		t.Fatal("worker received private settings")
	}
	if err := grants.store("sample", grant); err != nil {
		t.Fatal(err)
	}
	sealed, err := os.ReadFile(grants.path)
	if err != nil || bytes.Contains(sealed, []byte("fixture-")) {
		t.Fatal("unsealed settings", err)
	}
	if err := os.Mkdir(filepath.Join(data, "agent"), 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(data, "agent", "models.json"), []byte(`{"providers":{"sample":{"baseUrl":"https://other.example"}}}`), 0600); err != nil {
		t.Fatal(err)
	}
	host.Grants, err = OpenProviderGrants(data, assets)
	if err != nil {
		t.Fatal(err)
	}
	u, _ := url.Parse("https://model.example/v1/chat")
	other, _ := url.Parse("https://other.example/chat")
	if got, ok := host.Grants.lookup(grant.Reference, "POST", u); !ok || got.Secret != grant.Secret {
		t.Fatal("saved grant missing")
	}
	if _, ok := host.Grants.lookup(grant.Reference, "POST", other); ok {
		t.Fatal("worker settings changed authorized origin")
	}
	changed, err := host.prepareGrant("sample", map[string]json.RawMessage{"base_url": json.RawMessage(`"https://other.example"`)}, false, true)
	if err != nil || changed.Secret != "" || len(changed.Headers) != 0 || changed.Reference == grant.Reference {
		t.Fatal("origin change reused previous credentials", err)
	}
	discovery, err := host.prepareGrant("sample", map[string]json.RawMessage{}, true, false)
	if err != nil {
		t.Fatal(err)
	}
	host.Grants.discovery[discovery.Reference] = discovery
	models, _ := url.Parse("https://model.example/v1/models")
	if _, ok := host.Grants.lookup(discovery.Reference, "GET", models); !ok {
		t.Fatal("discovery denied its models route")
	}
	if _, ok := host.Grants.lookup(discovery.Reference, "POST", models); ok {
		t.Fatal("discovery allowed a write")
	}
	if _, ok := host.Grants.lookup(discovery.Reference, "GET", u); ok {
		t.Fatal("discovery accepted a different path")
	}
	if err := host.Grants.store("sample", providerGrant{}); err != nil {
		t.Fatal(err)
	}
	if _, ok := host.Grants.lookup(grant.Reference, "POST", u); ok {
		t.Fatal("revoked credential accepted")
	}
}

func TestWebHostAssetBootstrap(t *testing.T) {
	host := &WebHost{WebTransport: &WebTransport{Origin: "http://127.0.0.1:12345"}, AssetKey: "loader", Assets: fstest.MapFS{"host.html": {Data: []byte("entry")}, "view.js": {Data: []byte("script")}}}
	handler := host.Handler()
	get := func(name, key string, cookie *http.Cookie) *httptest.ResponseRecorder {
		r := httptest.NewRequest("GET", host.Origin+"/_ipad/assets/"+name, nil)
		if key != "" {
			r.Header.Set("X-Coursive-Assets", key)
		}
		if cookie != nil {
			r.AddCookie(cookie)
		}
		w := httptest.NewRecorder()
		handler.ServeHTTP(w, r)
		return w
	}
	if get("host.html", "", nil).Code != 404 || get("view.js", "", nil).Code != 404 {
		t.Fatal("unauthorized asset served")
	}
	response := get("host.html", "loader", nil)
	cookies := response.Result().Cookies()
	if response.Code != 200 || len(cookies) != 1 || !cookies[0].HttpOnly || cookies[0].SameSite != http.SameSiteStrictMode || cookies[0].Path != "/_ipad/assets/" {
		t.Fatal("invalid private loader cookie")
	}
	if get("view.js", "", cookies[0]).Code != 200 {
		t.Fatal("private subresource unavailable")
	}
}

func TestRelaySubstitutesOnlyAuthorizedCredentials(t *testing.T) {
	var hits int
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		hits++
		if r.Header.Get("Authorization") != "Bearer fixture-secret" || r.Header.Get("X-Trusted") != "native" ||
			r.Header.Get("X-Worker") != "" || r.Header.Get("X-Coursive-Host-Key") != "" {
			t.Error("incorrect upstream headers")
		}
		http.Redirect(w, r, "/unused", http.StatusTemporaryRedirect)
	}))
	defer server.Close()
	h := &WebHost{WebTransport: &WebTransport{Origin: "http://127.0.0.1:12345", HostKey: "worker"}, Grants: &ProviderGrants{saved: map[string]providerGrant{"sample": {Origins: []string{server.URL}, Reference: "fixture-ref", Secret: "fixture-secret", Headers: map[string]string{"X-Trusted": "native"}}}}}
	call := func(target, method, authorization string) int {
		data, _ := json.Marshal(map[string]any{"url": target, "method": method, "headers": map[string]string{"Authorization": authorization, "X-Trusted": "worker", "X-Worker": "drop"}})
		r := httptest.NewRequest("POST", "/_ipad/provider", bytes.NewReader(data))
		r.Header.Set("X-Coursive-Host-Key", "worker")
		w := httptest.NewRecorder()
		h.fetch(w, r)
		return w.Code
	}
	if got := call(server.URL, "POST", "Bearer fixture-ref"); got != 307 {
		t.Fatal(got)
	}
	if got := call(server.URL, "POST", "Bearer fixture-secret"); got != 403 {
		t.Fatal(got)
	}
	if got := call("https://models.dev/api.json", "POST", ""); got != 403 {
		t.Fatal(got)
	}
	if hits != 1 {
		t.Fatal("unexpected upstream requests", hits)
	}
}

func TestRelayOnlyContactsGrantedTargetsAndReturnsData(t *testing.T) {
	const body = "data: <script>alert(1)</script>\n\n"
	types := map[string]string{
		"/html": "text/html", "/svg": "image/svg+xml", "/xml": "application/xhtml+xml", "/missing": "",
		"/v1/models": "application/json; charset=us-ascii", "/stream": "text/event-stream", "/text": "text/plain",
	}
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		media, found := types[r.URL.Path]
		if !found || r.URL.Query().Get("key") != "a+b&c" {
			t.Error("unexpected path or missing substituted key")
		}
		if r.URL.Path == "/stream" && r.URL.Query().Get("alt") != "sse" {
			t.Error("missing SSE query")
		}
		w.Header().Set("Content-Type", media)
		w.Header().Set("X-Request-ID", "<script>")
		w.Header().Set("Request-ID", "abc.DEF_12:3-4")
		w.Header().Set("Retry-After", strings.Repeat("1", 129))
		w.Write([]byte(body))
	}))
	defer server.Close()
	host := WebHost{
		WebTransport: &WebTransport{HostKey: "host", Origin: "http://127.0.0.1:12345"},
		Grants: &ProviderGrants{
			saved:     map[string]providerGrant{"sample": {Reference: "saved", Origins: []string{server.URL}, Secret: "a+b&c"}},
			discovery: map[string]providerGrant{"list": {ListURLs: []string{server.URL + "/v1/models"}, Secret: "a+b&c"}},
		},
	}
	call := func(raw string) *httptest.ResponseRecorder {
		data, _ := json.Marshal(map[string]string{"url": raw, "method": "GET"})
		r := httptest.NewRequest("POST", "/_ipad/provider", bytes.NewReader(data))
		r.Header.Set("X-Coursive-Host-Key", "host")
		w := httptest.NewRecorder()
		host.fetch(w, r)
		return w
	}
	for _, raw := range []string{
		"http://127.0.0.1:9999/admin", "http://169.254.169.254/latest/meta-data/",
		"http://127.0.0.1:9999/admin?key=saved", "http://169.254.169.254/latest/meta-data/?key=saved",
		server.URL + "/v1/../admin?key=saved", server.URL + "/%2e%2e/admin?key=saved",
		server.URL + "/v1%2fadmin?key=saved", server.URL + "/bad%5Cpath?key=saved", server.URL + "/bad%0Apath?key=saved",
		server.URL + "/stream?key=list", server.URL + "/html?key=saved&key=list", server.URL + "/html?key=saved&q=%00",
	} {
		if got := call(raw).Code; got != http.StatusForbidden {
			t.Errorf("%s returned %d", raw, got)
		}
	}
	for route, want := range map[string]string{
		"/html?key=saved": "application/octet-stream", "/svg?key=saved": "application/octet-stream",
		"/xml?key=saved": "application/octet-stream", "/missing?key=saved": "application/octet-stream",
		"/stream?key=saved&alt=sse": "text/event-stream; charset=utf-8",
		"/v1/models?key=list":       "application/json; charset=utf-8", "/text?key=saved": "text/plain; charset=utf-8",
	} {
		w := call(server.URL + route)
		if w.Code != http.StatusOK || !w.Flushed || w.Body.String() != body || w.Header().Get("Content-Type") != want ||
			w.Header().Get("X-Content-Type-Options") != "nosniff" || w.Header().Get("Retry-After") != "" ||
			w.Header().Get("Request-ID") != "abc.DEF_12:3-4" || w.Header().Get("X-Request-ID") != "" {
			t.Errorf("%s: status %d, headers %v, body %q", route, w.Code, w.Header(), w.Body.String())
		}
	}
}

func TestWebHostAssetCookieFollowsTransport(t *testing.T) {
	for _, scheme := range []string{"http", "https"} {
		host := WebHost{
			WebTransport: &WebTransport{Origin: scheme + "://127.0.0.1:12345"},
			AssetKey:     "loader", Assets: fstest.MapFS{"host.html": {Data: []byte("entry")}},
		}
		r := httptest.NewRequest("GET", host.Origin+"/_ipad/assets/host.html", nil)
		r.Header.Set("X-Coursive-Assets", "loader")
		w := httptest.NewRecorder()
		host.Handler().ServeHTTP(w, r)
		cookies := w.Result().Cookies()
		if w.Code != 200 || len(cookies) != 1 || cookies[0].Secure != (scheme == "https") {
			t.Errorf("invalid %s bootstrap cookie, status %d", scheme, w.Code)
		}
	}
}

func TestGrantedPathKeepsItsSpelling(t *testing.T) {
	g := &ProviderGrants{saved: map[string]providerGrant{"x": {Reference: "ref", Origins: []string{"https://models.test"}}}}
	for _, p := range []string{"/v1beta/models/gemini:streamGenerateContent", "/v1/models/a,b;c!d*e(f)'g", "/v1/x@1/y/"} {
		target, ok := g.lookup("ref", "POST", &url.URL{Scheme: "https", Host: "models.test", Path: p})
		if !ok || target.URL.Path != p {
			t.Fatalf("%s: got %v, %v", p, target.URL, ok)
		}
		sent, err := url.Parse(target.URL.String())
		if err != nil || sent.Path != p {
			t.Fatalf("%s: sent as %v, %v", p, sent, err)
		}
	}
}
