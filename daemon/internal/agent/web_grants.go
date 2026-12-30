package agent

import (
	"context"
	"crypto/rand"
	"encoding/json"
	"errors"
	"io/fs"
	"maps"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"sync"
	"unicode"

	"github.com/walkerkiller/coursive/daemon/internal/vault"
	"github.com/walkerkiller/coursive/daemon/internal/vault/filecommit"
)

// Model configuration inside WebKit contains only this reference. Secrets and
// their destinations are committed together outside every worker storage root.
type providerGrant struct {
	BaseURL   string
	Reference string
	Origins   []string
	Secret    string
	Headers   map[string]string
	ListURLs  []string `json:",omitempty"`
}
type ProviderGrants struct {
	editing   chan struct{}
	mu        sync.RWMutex
	path      string
	builtin   map[string][]string
	saved     map[string]providerGrant
	discovery map[string]providerGrant
}

func OpenProviderGrants(data string, assets fs.FS) (*ProviderGrants, error) {
	g := &ProviderGrants{path: filepath.Join(data, "ipad-provider-grants.sealed"), saved: map[string]providerGrant{}, discovery: map[string]providerGrant{}}
	catalog, err := fs.ReadFile(assets, "provider-origins.json")
	if err != nil {
		return nil, err
	}
	if err = json.Unmarshal(catalog, &g.builtin); err != nil {
		return nil, err
	}
	sealed, err := os.ReadFile(g.path)
	if errors.Is(err, fs.ErrNotExist) {
		return g, nil
	}
	if err != nil {
		return nil, err
	}
	plain, err := vault.Unseal(string(sealed))
	if err != nil {
		return nil, errors.New("cannot open sealed provider settings")
	}
	if err = json.Unmarshal([]byte(plain), &g.saved); err != nil || g.saved == nil {
		return nil, errors.New("invalid provider settings")
	}
	return g, nil
}

// One edit owns the host update and its sealed record. A queued client
// can leave without waiting for another WebKit response.
func (g *ProviderGrants) beginEdit(ctx context.Context) (func(), error) {
	g.mu.Lock()
	if g.editing == nil {
		g.editing = make(chan struct{}, 1)
	}
	editing := g.editing
	g.mu.Unlock()
	select {
	case <-ctx.Done():
		return nil, ctx.Err()
	case editing <- struct{}{}:
		if err := ctx.Err(); err != nil {
			<-editing
			return nil, err
		}
		return func() { <-editing }, nil
	}
}

func (g *ProviderGrants) store(id string, grant providerGrant) error {
	g.mu.RLock()
	next := maps.Clone(g.saved)
	g.mu.RUnlock()
	if grant.Reference == "" {
		delete(next, id)
	} else {
		next[id] = grant
	}
	plain, err := json.Marshal(next)
	if err != nil {
		return err
	}
	sealed, err := vault.Seal(string(plain))
	if err != nil {
		return err
	}
	if err = filecommit.WriteFile(g.path, []byte(sealed), 0600); err != nil {
		return err
	}
	g.mu.Lock()
	g.saved = next
	g.mu.Unlock()
	return nil
}

func providerURL(raw string) (*url.URL, error) {
	u, err := url.Parse(raw)
	if err != nil || u.Hostname() == "" || u.User != nil || u.Fragment != "" || u.Opaque != "" || (u.Scheme != "https" && u.Scheme != "http") {
		return nil, errors.New("invalid model endpoint")
	}
	return u, nil
}

func modelOrigin(u *url.URL) string { return u.Scheme + "://" + strings.ToLower(u.Host) }

func freshReference(secret string) string {
	ref := "coursive-ref-" + rand.Text()
	if len(secret) > 4 {
		suffix := secret[len(secret)-4:]
		if strings.IndexFunc(suffix, func(r rune) bool { return r < 33 || r > 126 }) == -1 {
			ref += "-" + suffix
		}
	}
	return ref
}

// providerTarget binds the selected credentials to a fresh URL whose
// authority comes exclusively from native settings.
type providerTarget struct {
	providerGrant
	URL *url.URL
}

var modelSegment = regexp.MustCompile("^[A-Za-z0-9._~!$&'()*+,;=:@-]+$")

func validModelPath(u *url.URL) bool {
	if strings.Contains(strings.ToLower(u.EscapedPath()), "%2f") || strings.HasPrefix(u.Path, "//") {
		return false
	}
	for part := range strings.SplitSeq(u.Path, "/") {
		if part == "." || part == ".." || part != "" && !modelSegment.MatchString(part) {
			return false
		}
	}
	return true
}

func (g *ProviderGrants) lookup(reference, method string, u *url.URL) (providerTarget, bool) {
	if reference == "" || !validModelPath(u) {
		return providerTarget{}, false
	}
	g.mu.RLock()
	defer g.mu.RUnlock()
	origin := modelOrigin(u)
	if d, ok := g.discovery[reference]; ok {
		if method != "GET" {
			return providerTarget{}, false
		}
		for _, storedListURL := range d.ListURLs {
			if storedListURL == origin+u.EscapedPath() {
				target, err := providerURL(storedListURL)
				return providerTarget{d, target}, err == nil
			}
		}
		return providerTarget{}, false
	}
	for _, grant := range g.saved {
		if grant.Reference != reference {
			continue
		}
		for _, storedOrigin := range grant.Origins {
			if storedOrigin != origin {
				continue
			}
			target, err := providerURL(storedOrigin)
			if err != nil {
				return providerTarget{}, false
			}
			if u.Path != "" {
				rawParts := strings.Split(strings.TrimPrefix(u.Path, "/"), "/")
				escaped := make([]string, len(rawParts))
				for i, part := range rawParts {
					escaped[i] = url.PathEscape(part)
				}
				target.Path = "/" + strings.Join(rawParts, "/")
				target.RawPath = "/" + strings.Join(escaped, "/")
			}
			return providerTarget{grant, target}, true
		}
	}
	return providerTarget{}, false
}

var modelParam = regexp.MustCompile("^[A-Za-z0-9._~-]{1,128}$")

func modelQuery(raw string) (url.Values, bool) {
	q, err := url.ParseQuery(raw)
	if err != nil || len(q["key"]) > 1 || q.Has("key") && q.Get("key") == "" {
		return nil, false
	}
	for name, values := range q {
		if !modelParam.MatchString(name) {
			return nil, false
		}
		for _, value := range values {
			if strings.IndexFunc(value, unicode.IsControl) >= 0 {
				return nil, false
			}
		}
	}
	return q, true
}

func safeModelHeader(k string) bool {
	switch http.CanonicalHeaderKey(k) {
	case "Host", "Connection", "Content-Length", "Transfer-Encoding", "Proxy-Authorization", "Cookie", "Set-Cookie", "Origin", "Referer", "Accept-Encoding", "Upgrade", "Trailer", "Te":
		return false
	}
	return !strings.HasPrefix(strings.ToLower(k), "x-coursive-")
}
