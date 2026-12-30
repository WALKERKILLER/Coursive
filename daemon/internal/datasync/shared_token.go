package datasync

import (
	"cmp"
	"crypto/rand"
	"crypto/subtle"
	"encoding/json"
	"errors"
	"log/slog"
	"net"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
	"sync"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/vault/filecommit"
)

// Devices from before pairing share one token. Pairing them again leaves the
// token valid, so this computer remembers who still uses it until the learner
// retires it.
const (
	sharedTokenFile = "shared-token.json"
	deviceHeader    = "X-Coursive-Device"
	maxTokenClients = 50
	clientRecord    = 10 * time.Minute // between two writes for the same client
)

var replicaID = regexp.MustCompile("^[a-f0-9]{1,64}$")

// SharedToken is what the learner sees before retiring the token.
type SharedToken struct {
	// Active is false when no other device can know the current token.
	Active bool `json:"active"`
	// Since is when this computer began to record who uses it.
	Since   int64         `json:"since"`
	Clients []TokenClient `json:"clients"`
}

type TokenClient struct {
	// Name is empty for an app that does not say it yet.
	Name     string `json:"name"`
	Address  string `json:"address"`
	LastSeen int64  `json:"last_seen"`
}

type tokenClient struct {
	TokenClient
	ID string `json:"id,omitempty"`
}

type tokenUse struct {
	mu      sync.Mutex
	path    string
	loaded  bool
	saved   time.Time
	Active  bool          `json:"active"`
	Since   int64         `json:"since"`
	Clients []tokenClient `json:"clients"`
}

func (u *tokenUse) loadLocked() {
	if u.loaded {
		return
	}
	u.loaded = true
	b, err := os.ReadFile(u.path)
	if err == nil && json.Unmarshal(b, u) == nil {
		return
	}
	// A computer that shared its library before this record existed may have
	// handed the token to anyone.
	u.Active, u.Since, u.Clients = true, time.Now().UnixMilli(), nil
	u.saveLocked()
}

func (u *tokenUse) saveLocked() {
	b, err := json.Marshal(u)
	if err == nil {
		err = filecommit.WriteFile(u.path, b, 0o600)
	}
	if err != nil {
		slog.Warn("datasync: the use of the shared token was not recorded", "err", err)
	}
	u.saved = time.Now()
}

// reset starts over with a token that no other device has.
func (u *tokenUse) reset() {
	u.mu.Lock()
	defer u.mu.Unlock()
	u.loaded = true
	u.Active, u.Since, u.Clients = false, time.Now().UnixMilli(), nil
	u.saveLocked()
}

func (u *tokenUse) handOut() {
	u.mu.Lock()
	defer u.mu.Unlock()
	u.loadLocked()
	u.Active = true
	u.saveLocked()
}

func (u *tokenUse) status() SharedToken {
	u.mu.Lock()
	defer u.mu.Unlock()
	u.loadLocked()
	out := SharedToken{Active: u.Active, Since: u.Since, Clients: []TokenClient{}}
	for _, c := range u.Clients {
		out.Clients = append(out.Clients, c.TokenClient)
	}
	slices.SortFunc(out.Clients, func(a, b TokenClient) int { return cmp.Compare(b.LastSeen, a.LastSeen) })
	return out
}

// same reports whether a record and a request are the same device. An app
// that does not name itself is known by its address only, which every device
// on a USB cable shares.
func (c tokenClient) same(o tokenClient) bool {
	if c.ID != "" && o.ID != "" {
		return c.ID == o.ID
	}
	return c.Address == o.Address
}

// seen records a client of the token. It reports whether the client is new.
func (u *tokenUse) seen(c tokenClient) bool {
	u.mu.Lock()
	defer u.mu.Unlock()
	u.loadLocked()
	c.LastSeen = time.Now().UnixMilli()
	u.Active = true
	i := slices.IndexFunc(u.Clients, c.same)
	if i >= 0 {
		if c.ID == "" {
			c.ID, c.Name = u.Clients[i].ID, u.Clients[i].Name
		}
		named := c.ID != u.Clients[i].ID
		u.Clients[i] = c
		if named || time.Since(u.saved) > clientRecord {
			u.saveLocked()
		}
		return false
	}
	u.Clients = append(u.Clients, c)
	if len(u.Clients) > maxTokenClients {
		slices.SortFunc(u.Clients, func(a, b tokenClient) int { return cmp.Compare(b.LastSeen, a.LastSeen) })
		u.Clients = u.Clients[:maxTokenClients]
	}
	u.saveLocked()
	return true
}

// paired forgets a client that now proves itself with its own certificate.
func (u *tokenUse) paired(c tokenClient) bool {
	u.mu.Lock()
	defer u.mu.Unlock()
	u.loadLocked()
	before := len(u.Clients)
	u.Clients = slices.DeleteFunc(u.Clients, func(old tokenClient) bool {
		// Several devices can arrive through the loopback address.
		return c.same(old) && (old.ID != "" && old.ID == c.ID || !loopback(old.Address))
	})
	if len(u.Clients) == before {
		return false
	}
	u.saveLocked()
	return true
}

func loopback(address string) bool {
	ip := net.ParseIP(address)
	return ip != nil && ip.IsLoopback()
}

// deviceLabel names this device to the computer it syncs with.
func (c config) label() string {
	name := []rune(DeviceName())
	return c.DeviceID + " " + url.QueryEscape(string(name[:min(len(name), 80)]))
}

func clientOf(r *http.Request) tokenClient {
	var c tokenClient
	c.Address, _, _ = net.SplitHostPort(r.RemoteAddr)
	id, name, _ := strings.Cut(r.Header.Get(deviceHeader), " ")
	if replicaID.MatchString(id) {
		c.ID = id
		if name, err := url.QueryUnescape(name); err == nil && len(name) <= 320 {
			c.Name = strings.Map(func(r rune) rune {
				if r < ' ' || r == 0x7f {
					return -1
				}
				return r
			}, name)
		}
	}
	return c
}

// noteToken records each client with the right token before serving it.
func (s *Service) noteToken(token, own string, next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if subtle.ConstantTimeCompare([]byte(r.Header.Get("Authorization")), []byte("Bearer "+token)) == 1 {
			// This computer syncs with its own host through the same port.
			if c := clientOf(r); c.ID != own && s.tokenUse().seen(c) {
				s.publish("devices_changed", nil)
			}
		}
		next.ServeHTTP(w, r)
	})
}

func (s *Service) tokenUse() *tokenUse {
	s.sharedOnce.Do(func() { s.shared = &tokenUse{path: filepath.Join(s.Roots.Data, sharedTokenFile)} })
	return s.shared
}

// SharedToken lists the devices that still use the shared token.
func (s *Service) SharedToken() SharedToken {
	if !s.Status().Embedded {
		return SharedToken{Clients: []TokenClient{}}
	}
	return s.tokenUse().status()
}

// RetireSharedToken replaces the token. Devices that still use it have to
// pair. Paired devices never held it and keep syncing.
func (s *Service) RetireSharedToken() error {
	if !s.controlAvailable() {
		return ErrBusy
	}
	defer s.control.Unlock()
	s.hostMu.Lock()
	defer s.hostMu.Unlock()
	if !s.Status().Embedded {
		return ErrNotConfigured
	}
	if s.Seal == nil {
		return errors.New("无法安全保存密码")
	}
	token := rand.Text() + rand.Text()
	sealed, err := s.Seal(token)
	if err != nil {
		return err
	}
	s.mu.Lock()
	next := s.cfg
	next.Pass = sealed
	err = s.installConnectionLocked(next, token)
	s.mu.Unlock()
	if err != nil {
		return err
	}
	s.tokenUse().reset()
	// The port stays open. Only the handler behind it changes.
	s.host = nil
	if _, err = s.listen(token); err == nil {
		s.publish("devices_changed", nil)
	}
	return err
}
