package datasync

import (
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"testing"
)

func TestSyncRejectsUnsafeEndpoints(t *testing.T) {
	s := &Service{}
	for _, raw := range []string{
		"file:///tmp/data", "gopher://127.0.0.1/", "https://name:secret@server/", "https://server/?param=x",
		"https://server/#fragment", "https://server/a/../b", "https://server/%2e%2e/b", "https://server/a%5cb",
		"https:///missing", "https://server:65536/", "https://server:0", "https:opaque", "http://[::1]/%00",
	} {
		u, err := url.Parse(raw)
		if err != nil {
			t.Fatal("invalid test URL", err)
		}
		if _, err := (&Client{Base: u}).targetURL(""); err == nil {
			t.Errorf("DAV accepted %s", raw)
		}
		if _, err := s.cloudStorage(config{URL: raw, User: "user"}, "token"); err == nil {
			t.Errorf("cloud accepted %s", raw)
		}
	}
	for _, host := range []string{"", "bad host", "bad\nhost", "user@host", "host/path", "host:bad"} {
		if _, err := (&Client{Base: &url.URL{Scheme: "https", Host: host}}).targetURL(""); err == nil {
			t.Errorf("accepted host %q", host)
		}
	}
	if _, err := (&Client{}).targetURL(""); err == nil {
		t.Fatal("nil base accepted")
	}
	if _, err := s.cloudStorage(config{URL: "http://192.168.1.10/", User: "user"}, "token"); err == nil {
		t.Fatal("cloud allowed plain HTTP outside loopback")
	}
}

func TestWebDAVTargetEscapesSegmentsAndPreservesCollections(t *testing.T) {
	const base = "http://192.168.1.10/dav/"
	u, _ := url.Parse(base)
	dav := Client{Base: u}
	for _, p := range []string{"../x", "a/../b", ".", "a/./b", "/absolute", "//other.test", "a\\b", "bad\x00name"} {
		if _, err := dav.targetURL(p); err == nil {
			t.Errorf("accepted relative path %q", p)
		}
	}
	for p, want := range map[string]string{
		"": base, "devices/": base + "devices/", "a b/x?#": base + "a%20b/x%3F%23",
	} {
		if got, err := dav.targetURL(p); err != nil || got != want {
			t.Errorf("%q: got %q, %v", p, got, err)
		}
	}
	dav.Base, _ = url.Parse("https://host/library%2Farchive/")
	if got, err := dav.targetURL("a/"); err != nil || got != "https://host/library%2Farchive/a/" {
		t.Errorf("lost encoded slash: %s, %v", got, err)
	}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.EscapedPath() != "/dav/new%20collection/" {
			t.Error("wrong collection URL", r.Method, r.URL)
		}
		if r.Method == "MKCOL" {
			w.WriteHeader(http.StatusForbidden)
		} else if r.Method != "PROPFIND" {
			t.Error("unexpected method", r.Method)
		}
	}))
	defer srv.Close()
	dav.Base, _ = url.Parse(srv.URL + "/dav/")
	if err := dav.MkdirAll(t.Context(), "new collection"); err != nil {
		t.Fatal(err)
	}
}

func TestCloudBuildsSeparateListAndObjectURLs(t *testing.T) {
	s := &Service{}
	prefix := "/sync/v1/" + sum([]byte("user\x00folder")) + "/"
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") != "Bearer token" {
			t.Error("missing authorization")
		}
		switch r.URL.RequestURI() {
		case prefix + "?list=root", prefix + "?list=devices", prefix + "?list=objects":
			io.WriteString(w, "[]")
		case prefix + "objects/one":
			io.WriteString(w, "data")
		default:
			t.Errorf("unexpected request %s", r.URL.RequestURI())
		}
	}))
	defer srv.Close()
	for _, raw := range []string{"https://192.168.1.10/sync/", "http://localhost:9090/sync", "http://[::1]/sync"} {
		fs, err := s.cloudStorage(config{URL: raw, User: "user", Folder: "folder"}, "token")
		if err != nil {
			t.Fatal(err)
		}
		if got := fs.Transport.(*CloudTransport).endpoint.Path; got != prefix {
			t.Errorf("base path %q", got)
		}
		fs.close()
	}
	fs, err := s.cloudStorage(config{URL: srv.URL + "/sync", User: "user", Folder: "folder"}, "token")
	if err != nil {
		t.Fatal(err)
	}
	defer fs.close()
	f := fs.Transport.(*CloudTransport)
	invalid := []string{"../other", "a/../b", "/absolute", "?list=root", "devices/a?key=x", "a%2fb", ".", "a\\b", "a\x00b"}
	for _, p := range invalid {
		if _, err := f.request(t.Context(), "GET", p, nil, ""); err == nil {
			t.Errorf("cloud accepted path %q", p)
		}
	}
	if _, err := f.list(t.Context(), "root&extra=x"); err == nil {
		t.Error("cloud accepted arbitrary list query")
	}
	for _, kind := range []string{"root", "devices", "objects"} {
		if _, err := f.list(t.Context(), kind); err != nil {
			t.Fatal(err)
		}
	}
	resp, err := f.request(t.Context(), "GET", "objects/one", nil, "")
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
}

func TestWebDAVRedirectStaysOnConfiguredOrigin(t *testing.T) {
	other := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		t.Error("followed redirect to unconfigured server")
	}))
	defer other.Close()
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/dav":
			http.Redirect(w, r, "/dav/", http.StatusTemporaryRedirect)
		case "/dav/":
			io.WriteString(w, "ok")
		default:
			http.Redirect(w, r, other.URL, http.StatusTemporaryRedirect)
		}
	}))
	defer srv.Close()
	base, _ := url.Parse(srv.URL)
	dav := Client{Base: base, HC: srv.Client()}
	body, _, err := dav.Get(t.Context(), "dav")
	if err != nil {
		t.Fatal(err)
	}
	body.Close()
	if _, _, err := dav.Get(t.Context(), "elsewhere"); err == nil {
		t.Fatal("accepted cross-origin redirect")
	}
}
