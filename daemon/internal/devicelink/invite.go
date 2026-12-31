package devicelink

import (
	"encoding/base64"
	"encoding/hex"
	"errors"
	"net"
	"net/netip"
	"net/url"
	"slices"
	"strings"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/relay"
)

const (
	inviteLife    = 5 * time.Minute
	maxCandidates = 16
)

var ErrInvitation = errors.New("配对码无效或已过期，请在另一台设备上重新生成")

// invitation is everything a device needs to find this one and to know that
// it found the right one: where it may be, its certificate and a code that
// works once.
type invitation struct {
	addresses []string
	relay     *relay.Route
	digest    string
	code      string
}

// String is the short link that the QR code also carries.
func (i invitation) String() string {
	raw, _ := hex.DecodeString(i.digest)
	q := url.Values{"v": {"1"}, "k": {base64.RawURLEncoding.EncodeToString(raw)}, "c": {i.code}, "a": i.addresses}
	if i.relay != nil {
		q.Set("r", i.relay.URL)
		q.Set("m", i.relay.Room)
	}
	return "coursive://pair?" + q.Encode()
}

func parseInvitation(link string) (invitation, error) {
	u, err := url.Parse(strings.TrimSpace(link))
	if err != nil || len(link) > 4096 || u.Scheme != "coursive" || u.Host != "pair" {
		return invitation{}, ErrInvitation
	}
	q := u.Query()
	key, err := base64.RawURLEncoding.DecodeString(q.Get("k"))
	i := invitation{addresses: q["a"], digest: hex.EncodeToString(key), code: q.Get("c")}
	if err != nil || len(key) != 32 || q.Get("v") != "1" || len(i.code) < 16 || len(i.code) > 128 {
		return invitation{}, ErrInvitation
	}
	i.relay = known(&relay.Route{URL: q.Get("r"), Room: q.Get("m")})
	if i.addresses = usable(i.addresses); len(i.addresses) == 0 && i.relay == nil {
		return invitation{}, ErrInvitation
	}
	return i, nil
}

// usable keeps well-formed address and port pairs. They come from the other
// device, which may only name places to try.
func usable(addresses []string) []string {
	var out []string
	for _, a := range addresses {
		if p, err := netip.ParseAddrPort(a); err == nil && p.Port() != 0 && !p.Addr().IsUnspecified() && !p.Addr().IsMulticast() && !slices.Contains(out, a) {
			out = append(out, a)
		}
		if len(out) == maxCandidates {
			break
		}
	}
	return out
}

// candidates lists where this device may be reached on its networks.
func candidates(port string) []string {
	addresses, err := net.InterfaceAddrs()
	if err != nil {
		return nil
	}
	var out []string
	for _, a := range addresses {
		p, err := netip.ParsePrefix(a.String())
		if err == nil && p.Addr().Is4() && !p.Addr().IsLoopback() && p.Addr().IsGlobalUnicast() {
			out = append(out, net.JoinHostPort(p.Addr().String(), port))
		}
	}
	return out[:min(len(out), maxCandidates)]
}
