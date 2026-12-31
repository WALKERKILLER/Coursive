package devicelink

import (
	"cmp"
	"slices"
	"time"
)

// Invitation is one QR code and the same text as a link.
type Invitation struct {
	Link      string `json:"link"`
	ExpiresAt int64  `json:"expires_at"`
}

// Joining is the progress of using another device's invitation: connecting,
// waiting for its owner, accepted, declined or failed.
type Joining struct {
	// ID is the other device's.
	ID    string `json:"id"`
	State string `json:"state"`
	Name  string `json:"name"`
	Error string `json:"error"`
}

// LinkedDevice is a paired device as this one sees it.
type LinkedDevice struct {
	Device
	Grants Grants `json:"grants"`
	// Offers are the grants that the other device gave this one.
	Offers Grants `json:"offers"`
	// State is online, offline, removed when the other device no longer
	// accepts this one, or replaced while it serves a copy of this one.
	State     string   `json:"state"`
	PairedAt  int64    `json:"paired_at"`
	LastSeen  int64    `json:"last_seen"`
	Addresses []string `json:"addresses"`
	// Relay is where the device can be met when no address works, or empty.
	Relay string `json:"relay"`
	// Relayed tells that the last contact came through a relay.
	Relayed bool `json:"relayed"`
}

// Devices is everything the Devices page shows.
type Devices struct {
	Self Device `json:"self"`
	// CanInvite is false where the system stops a listening app.
	CanInvite bool           `json:"can_invite"`
	Paired    []LinkedDevice `json:"paired"`
	// Requests are devices that used an invitation and wait for an answer.
	Requests []Device `json:"requests"`
	Joining  *Joining `json:"joining,omitempty"`
	// Relay is the one that this computer uses.
	Relay *Relay `json:"relay,omitempty"`
}

func (n *Node) Devices() Devices {
	self := n.Self()
	n.mu.Lock()
	defer n.mu.Unlock()
	now := time.Now()
	n.expireLocked(now)
	out := Devices{Self: self, CanInvite: n.desktop, Paired: []LinkedDevice{}, Requests: []Device{}, Relay: n.relayLocked()}
	for _, p := range n.sortedLocked() {
		state := "offline"
		if p.Refused {
			state = "removed"
		} else if n.replaced[p.ID] {
			state = "replaced"
		} else if now.Sub(n.online[p.ID]) <= seenFor {
			state = "online"
		}
		where := ""
		if p.Relay != nil {
			where = p.Relay.URL
		}
		out.Paired = append(out.Paired, LinkedDevice{
			Device: p.Device, Grants: p.Grants, Offers: p.Offers, State: state, PairedAt: p.PairedAt, LastSeen: p.LastSeen,
			Addresses: append([]string{}, p.Addresses...), Relay: where, Relayed: n.relayed[p.ID],
		})
	}
	for _, r := range n.requests {
		if !r.accepted {
			out.Requests = append(out.Requests, r.Device)
		}
	}
	slices.SortFunc(out.Requests, func(a, b Device) int { return cmp.Compare(a.ID, b.ID) })
	if n.join != nil {
		joining := n.join.Joining
		out.Joining = &joining
	}
	return out
}
