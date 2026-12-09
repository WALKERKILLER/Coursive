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
