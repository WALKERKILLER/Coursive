package mineru

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
)

// Only the provider's reservation is simulated. PUT and any subsequent
// redirect traverse an actual loopback HTTP server.
type reservationTransport struct {
	storage   string
	transport http.RoundTripper
}

func (r reservationTransport) RoundTrip(req *http.Request) (*http.Response, error) {
	if req.URL.String() != UploadRequestEndpoint("flash") {
		return r.transport.RoundTrip(req)
	}
	payload := fmt.Sprintf(`{"code":0,"data":{"task_id":"test","file_url":%q}}`, r.storage)
	return &http.Response{Request: req, StatusCode: 200, Body: io.NopCloser(strings.NewReader(payload)), Header: make(http.Header)}, nil
}

func TestReviewedUploadEnforcesResolvedDestinationAtTransport(t *testing.T) {
	const payload = "private file bytes"
	for _, allow := range []bool{false, true} {
		t.Run(fmt.Sprint("consent-", allow), func(t *testing.T) {
			var uploads, redirects atomic.Int64
			storage := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				if r.URL.Path != "/object" {
					redirects.Add(1)
					return
				}
				n, e := io.Copy(io.Discard, r.Body)
				if e != nil {
					t.Error(e)
				}
				uploads.Add(n)
				http.Redirect(w, r, "/other", http.StatusFound)
			}))
			defer storage.Close()
			dir := t.TempDir()
			svc := NewService(filepath.Join(dir, "settings"), nil, nil)
			destination := storage.URL + "/object"
			svc.hc.Transport = reservationTransport{destination, http.DefaultTransport}
			file := filepath.Join(dir, "document.pdf")
			if err := os.WriteFile(file, []byte(payload), 0600); err != nil {
				t.Fatal(err)
			}
			asked := 0
			ctx := ReviewUpload(t.Context(), "flash", svc.Status().Options, svc.Status().CredentialFingerprint, func(_ context.Context, url string) error {
				asked++
				if allow && url == destination {
					return nil
				}
				return errors.New("user declined the destination")
			})
			_, _, err := svc.Parse(ctx, file, filepath.Join(dir, "result"), func(string, float64) {})
			if err == nil || asked != 1 || redirects.Load() != 0 {
				t.Fatalf("error %v, reviews %d, redirected %d", err, asked, redirects.Load())
			}
			want := int64(0)
			if allow {
				want = int64(len(payload))
			}
			if n := uploads.Load(); n != want {
				t.Fatalf("sent %d bytes, want %d", n, want)
			}
		})
	}
}

func TestReviewedParseRejectsRotatedCredentialBeforeProviderContact(t *testing.T) {
	dir := t.TempDir()
	svc := NewService(filepath.Join(dir, "settings"), nil, nil)
	svc.token = "synthetic-first-same-tail"
	status := svc.Status()
	ctx := ReviewUpload(t.Context(), status.Mode, status.Options, status.CredentialFingerprint, nil)
	svc.token = "synthetic-second-same-tail"
	var contacted atomic.Bool
	svc.hc.Transport = denyProviderContact(func() { contacted.Store(true) })
	file := filepath.Join(dir, "input.pdf")
	if err := os.WriteFile(file, []byte("synthetic local document"), 0600); err != nil {
		t.Fatal(err)
	}
	_, _, err := svc.Parse(ctx, file, filepath.Join(dir, "result"), func(string, float64) {})
	if err == nil || contacted.Load() {
		t.Fatal("credential change reached provider")
	}
}

type denyProviderContact func()

func (d denyProviderContact) RoundTrip(*http.Request) (*http.Response, error) {
	d()
	return nil, errors.New("unexpected contact")
}

func TestMissingUploadReviewDeniesTransfer(t *testing.T) {
	if err := ConfirmUpload(t.Context(), "https://storage.example.test/page"); err == nil {
		t.Fatal("missing approval allowed upload")
	}
	var contacted atomic.Bool
	c := client{hc: &http.Client{Transport: denyProviderContact(func() { contacted.Store(true) })}}
	file := filepath.Join(t.TempDir(), "page.png")
	if err := os.WriteFile(file, []byte("page"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := c.putOnce(t.Context(), "https://storage.example.test/page", file); err == nil || contacted.Load() {
		t.Fatal("unreviewed upload reached transport", err)
	}
}
