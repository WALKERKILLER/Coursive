package server

import (
	"errors"
	"net/http"

	"github.com/walkerkiller/coursive/daemon/internal/datasync"
	"github.com/walkerkiller/coursive/daemon/internal/devicelink"
)

// Pairing this device with others of the same owner. Only the app calls these.
// Contract: docs/specs/0060-device-links.md

type inviteDevice struct {
	// USB reaches a tablet on a cable without a shared network.
	USB bool `json:"usb"`
}

type joinDevice struct {
	Link string `json:"link"`
}

// useRelay names the relay that other devices can come through. An empty key
// keeps the one for the same address.
type useRelay struct {
	URL string `json:"url"`
	Key string `json:"key"`
}

type answerDevice struct {
	Accept bool              `json:"accept"`
	Grants devicelink.Grants `json:"grants"`
}

func (s *Server) deviceRoutes(h func(string, func(http.ResponseWriter, *http.Request) (any, error))) {
	device := func(do func(*devicelink.Node, *http.Request) (any, error)) func(http.ResponseWriter, *http.Request) (any, error) {
		return func(_ http.ResponseWriter, r *http.Request) (any, error) {
			if s.Data == nil || s.Data.Link == nil {
				return nil, apiError{http.StatusServiceUnavailable, "设备连接不可用，请重新启动 Coursive"}
			}
			out, err := do(s.Data.Link, r)
			var known apiError
			var relay devicelink.RelayProblem
			switch {
			case err == nil:
				if out == nil {
					out = s.Data.Link.Devices()
				}
				return out, nil
			case errors.As(err, &known):
				return nil, err
			case errors.As(err, &relay):
				return nil, apiError{http.StatusUnprocessableEntity, relay.Error()}
			case errors.Is(err, devicelink.ErrUnknown):
				return nil, apiError{http.StatusNotFound, err.Error()}
			}
			return nil, badRequest(err.Error())
		}
	}
	h("GET /api/devices", device(func(*devicelink.Node, *http.Request) (any, error) { return nil, nil }))
	h("GET /api/devices/places", device(s.placesElsewhere))
	h("GET /api/devices/cards", device(func(*devicelink.Node, *http.Request) (any, error) { return s.remote.list(), nil }))
	h("POST /api/devices/{id}/cards/{card}", device(s.answerRemoteCard))
	h("GET /api/devices/work", device(func(n *devicelink.Node, r *http.Request) (any, error) { return s.workElsewhere(r.Context(), n) }))
	h("POST /api/devices/work", device(s.askForWork))
	h("DELETE /api/devices/work", device(s.forgetWork))
	h("DELETE /api/devices/work/{id}", device(s.forgetWork))
	h("POST /api/devices/invitations", device(func(n *devicelink.Node, r *http.Request) (any, error) {
		var in inviteDevice
		if err := decode(r, &in); err != nil {
			return nil, err
		}
		var usb []string
		if in.USB {
			if err := datasync.ReverseUSB(r.Context()); err != nil {
				return nil, err
			}
			usb = []string{"127.0.0.1:" + devicelink.Port}
		}
		return n.Invite(usb...)
	}))
	h("GET /api/devices/shared-token", func(http.ResponseWriter, *http.Request) (any, error) { return s.Data.SharedToken(), nil })
	h("DELETE /api/devices/shared-token", func(http.ResponseWriter, *http.Request) (any, error) {
		if err := s.Data.RetireSharedToken(); err != nil {
			return nil, dataErr(err)
		}
		return s.Data.SharedToken(), nil
	})
	h("POST /api/devices/join", device(func(n *devicelink.Node, r *http.Request) (any, error) {
		var in joinDevice
		if err := decode(r, &in); err != nil {
			return nil, err
		}
		return nil, n.Join(s.Ctx, in.Link)
	}))
	h("PUT /api/devices/relay", device(func(n *devicelink.Node, r *http.Request) (any, error) {
		var in useRelay
		if err := decode(r, &in); err != nil {
			return nil, err
		}
		return nil, n.UseRelay(r.Context(), in.URL, in.Key)
	}))
	h("DELETE /api/devices/relay", device(func(n *devicelink.Node, _ *http.Request) (any, error) {
		return nil, n.ForgetRelay()
	}))
	h("POST /api/devices/claim", device(func(n *devicelink.Node, _ *http.Request) (any, error) {
		n.Claim()
		return nil, nil
	}))
	h("DELETE /api/devices/join", device(func(n *devicelink.Node, _ *http.Request) (any, error) {
		n.CancelJoin()
		return nil, nil
	}))
	h("POST /api/devices/requests/{id}", device(func(n *devicelink.Node, r *http.Request) (any, error) {
		var in answerDevice
		if err := decode(r, &in); err != nil {
			return nil, err
		}
		if in.Accept && in.Grants.Sync {
			if err := s.shareLibrary(r); err != nil {
				return nil, err
			}
		}
		return nil, n.Answer(r.PathValue("id"), in.Accept, in.Grants)
	}))
	h("PATCH /api/devices/{id}", device(func(n *devicelink.Node, r *http.Request) (any, error) {
		var in devicelink.Grants
		if err := decode(r, &in); err != nil {
			return nil, err
		}
		if in.Sync {
			if err := s.shareLibrary(r); err != nil {
				return nil, err
			}
		}
		return nil, n.Allow(r.PathValue("id"), in)
	}))
	h("DELETE /api/devices/{id}", device(func(n *devicelink.Node, r *http.Request) (any, error) {
		id := r.PathValue("id")
		if err := n.Remove(id); err != nil {
			return nil, err
		}
		// Without the device there is nothing left to sync with.
		if s.Data.Status().Peer == id {
			_, err := s.Data.BeginSwitch(s.Ctx, datasync.Settings{Kind: "off"})
			return nil, err
		}
		return nil, nil
	}))
}

// shareLibrary makes this computer the one its paired devices sync with.
func (s *Server) shareLibrary(r *http.Request) error {
	if err := s.Data.HostReplica(r.Context()); err != nil {
		return err
	}
	s.Data.Soon(s.Ctx)
	return nil
}
