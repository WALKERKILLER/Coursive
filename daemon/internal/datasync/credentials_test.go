package datasync

import (
	"context"
	"errors"
	"net/http"
	"testing"
	"time"
)

func TestWebDAVPasswordFollowsItsAddressAndAccount(t *testing.T) {
	current := davServerForAccounts(t, map[string]string{"me": "secret", "guest": ""}).URL
	other := davServerForAccounts(t, map[string]string{"me": ""}).URL
	for _, flow := range []struct {
		name string
		run  func(context.Context, *Service, Settings) error
	}{
		{"webdav", func(ctx context.Context, s *Service, in Settings) error {
			_, err := s.Configure(ctx, in)
			return err
		}},
		{"folder", func(ctx context.Context, s *Service, in Settings) error {
			in.Kind = "folder"
			_, err := s.Configure(ctx, in)
			return err
		}},
		{"preview", func(ctx context.Context, s *Service, in Settings) error {
			in.Kind = "folder"
			_, err := s.FolderPreview(ctx, in)
			return err
		}},
	} {
		t.Run(flow.name, func(t *testing.T) {
			empty := ""
			for _, attempt := range []struct {
				name, base, user string
				password         *string
				wantsChallenge   bool
			}{
				{"same owner and new collection", current + "/dav/", " me ", nil, false},
				{"new address", other + "/dav", "me", nil, false},
				{"new account", current + "/dav", "guest", nil, false},
				{"explicit empty password", current + "/dav", "me", &empty, true},
			} {
				t.Run(attempt.name, func(t *testing.T) {
					d := newDevice(t)
					connect(t, d, current, false)
					d.write(t, "library/courses/pilot/course.json", `{"id":"pilot"}`, time.Hour)
					err := flow.run(t.Context(), d.Service, Settings{
						URL: attempt.base, User: attempt.user, Pass: attempt.password,
						Folder: "Another collection", CourseIDs: []string{"pilot"},
					})
					if attempt.wantsChallenge {
						var response *HTTPError
						if !errors.As(err, &response) || response.Status != http.StatusUnauthorized {
							t.Fatalf("blank password did not get the expected authentication challenge: %v", err)
						}
						if st := d.Status(); !st.HasPassword || st.User != "me" || st.URL != current+"/dav/" {
							t.Fatalf("a rejected attempt changed the saved connection: %+v", st)
						}
						return
					}
					if err != nil {
						t.Fatalf("connection did not use the expected credentials: %v", err)
					}
					if flow.name == "preview" {
						if st := d.Status(); !st.HasPassword || st.User != "me" || st.URL != current+"/dav/" {
							t.Fatalf("preview changed the saved connection: %+v", st)
						}
					}
				})
			}
		})
	}
}
