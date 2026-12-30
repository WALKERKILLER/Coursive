package datasync

import (
	"bytes"
	"compress/gzip"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path"
	"strings"
	"sync/atomic"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/cloudsync"
	"github.com/walkerkiller/coursive/daemon/internal/devicelink"
)

var errPreparing = errors.New("对方正在准备资料库，完成后会自动继续")
var errNotShared = errors.New("对方没有与这台设备共享资料库，请在那台设备上打开同步")
var errRetired = errors.New("那台电脑已停用旧连接码，请在「我的设备」中重新配对")

// CloudTransport uses the same immutable object and causal manifest model
// as folder replicas. Each instance belongs to a single attempt.
type CloudTransport struct {
	endpoint       *url.URL
	token          string
	device         string // Names this device to a computer that shares its library.
	pinCompression bool
	linked         bool // A certificate, not a token, names this device.
	client         *http.Client
	revisions      map[string]string
	round          *cloudRound
}

func (s *Service) cloudStorage(c config, token string) (*folderStorage, error) {
	if c.Linked {
		return s.linkedStorage(c)
	}
	u, err := url.Parse(c.URL)
	base, baseErr := syncBase(u)
	if err != nil || baseErr != nil || token == "" || c.User == "" || strings.ContainsAny(token, "\r\n") ||
		(u.Scheme != "https" && u.Hostname() != "127.0.0.1" && u.Hostname() != "localhost" && u.Hostname() != "::1") {
		return nil, errors.New("请填写 HTTPS 云服务地址、账号和访问令牌")
	}
	hc := http.Client{Timeout: 30 * time.Minute}
	if s.HC != nil {
		hc = *s.HC
	}
	if c.TLSPin != "" {
		if u.Scheme != "https" {
			return nil, errors.New("指纹配对需要 HTTPS")
		}
		hc.Transport, err = cloudsync.Pinned(c.TLSPin)
		if err != nil {
			return nil, err
		}
	}
	hc.CheckRedirect = func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }
	device := ""
	if c.TLSPin != "" {
		device = c.label()
	}
	key := sum([]byte(c.User + "\x00" + c.Folder))
	base.Path = path.Join("/", path.Clean(u.Path), "v1", key) + "/"
	base.RawPath = ""
	return &folderStorage{&CloudTransport{
		device: device, pinCompression: c.TLSPin != "", endpoint: base, token: token, client: &hc, revisions: map[string]string{},
	}}, nil
}

// linkedStorage talks to a paired device. Its certificate replaces the token.
func (s *Service) linkedStorage(c config) (*folderStorage, error) {
	if s.Link == nil {
		return nil, devicelink.ErrUnknown
	}
	u, err := url.Parse(c.URL)
	base, baseErr := syncBase(u)
	if err != nil || baseErr != nil || u.Scheme != "https" {
		return nil, errSyncURL
	}
	link, err := s.Link.Transport(c.TLSPin)
	if err != nil {
		return nil, err
	}
	client := &http.Client{
		Timeout:       30 * time.Minute,
		Transport:     link,
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}
	key := sum([]byte(c.User + "\x00" + c.Folder))
	base.Path = path.Join("/", path.Clean(u.Path), "v1", key) + "/"
	base.RawPath = ""
	return &folderStorage{&CloudTransport{
		device: c.label(), linked: true, pinCompression: true, endpoint: base, client: client, revisions: map[string]string{},
	}}, nil
}

// sentBody tells a local file that could not be read from a lost connection.
type sentBody struct {
	io.ReadCloser
	broken atomic.Bool
}

func (b *sentBody) Read(p []byte) (int, error) {
	n, err := b.ReadCloser.Read(p)
	if err != nil && !errors.Is(err, io.EOF) {
		b.broken.Store(true)
	}
	return n, err
}

func (b *sentBody) failed() bool { return b != nil && b.broken.Load() }

func (f *CloudTransport) close() { f.client.CloseIdleConnections() }

func (f *CloudTransport) request(ctx context.Context, method, p string, r io.Reader, condition string) (*http.Response, error) {
	if !validFolderPath(p) || !validSyncPath(p) || strings.ContainsAny(p, "?#%") {
		return nil, errLineage
	}
	targetURL := f.endpoint.JoinPath(p)
	req, err := http.NewRequestWithContext(ctx, method, targetURL.String(), r)
	if err != nil {
		return nil, err
	}
	if method == "PUT" && strings.HasPrefix(p, "devices/") && f.pinCompression {
		var compressed bytes.Buffer
		writer, _ := gzip.NewWriterLevel(&compressed, gzip.BestSpeed)
		if _, err = io.Copy(writer, r); err != nil {
			return nil, err
		}
		if err = writer.Close(); err != nil {
			return nil, err
		}
		req.Body = io.NopCloser(&compressed)
		req.ContentLength = int64(compressed.Len())
		req.Header.Set("Content-Encoding", "gzip")
	}
	return f.send(req, condition)
}

func (f *CloudTransport) send(req *http.Request, condition string) (*http.Response, error) {
	if !f.linked {
		req.Header.Set("Authorization", "Bearer "+f.token)
	}
	if f.device != "" {
		req.Header.Set(deviceHeader, f.device)
	}
	conditionalRead := req.Method == "GET" && condition != ""
	if condition == "*" || conditionalRead {
		req.Header.Set("If-None-Match", condition)
	} else if condition != "" {
		req.Header.Set("If-Match", condition)
	}
	var body *sentBody
	if f.linked && req.Body != nil {
		body = &sentBody{ReadCloser: req.Body}
		req.Body = body
	}
	resp, err := f.client.Do(req)
	for _, known := range []error{devicelink.ErrUnreachable, devicelink.ErrRemoved, devicelink.ErrReplaced} {
		if errors.Is(err, known) {
			return nil, known // Without the addresses that were tried.
		}
	}
	if err != nil {
		if f.linked && req.Context().Err() == nil && !body.failed() {
			return nil, devicelink.ErrUnreachable // The other device went away during the request.
		}
		return nil, err
	}
	if conditionalRead && resp.StatusCode == http.StatusNotModified {
		if resp.Header.Get("ETag") != condition {
			resp.Body.Close()
			return nil, ErrChanged
		}
		return resp, nil
	}
	if resp.StatusCode >= 200 && resp.StatusCode < 300 {
		return resp, nil
	}
	resp.Body.Close()
	switch resp.StatusCode {
	case 404:
		return nil, os.ErrNotExist
	case 412:
		if condition == "*" {
			return nil, os.ErrExist
		}
		return nil, ErrChanged
	case 401, 403:
		if f.linked {
			return nil, errNotShared
		}
		if f.device != "" {
			return nil, errRetired
		}
		return nil, errors.New("云端授权无效，请更新访问令牌")
	case http.StatusServiceUnavailable:
		if f.linked {
			return nil, errPreparing
		}
		fallthrough
	default:
		return nil, fmt.Errorf("云端暂时不可用（HTTP %d）", resp.StatusCode)
	}
}

func (f *CloudTransport) list(ctx context.Context, kind string) ([]string, error) {
	targetURL := *f.endpoint
	switch kind {
	case "root":
		targetURL.RawQuery = "list=root"
	case "devices":
		targetURL.RawQuery = "list=devices"
	case "objects": // preflight checks live references before joining a library
		targetURL.RawQuery = "list=objects"
	default:
		return nil, errLineage
	}
	req, err := http.NewRequestWithContext(ctx, "GET", targetURL.String(), nil)
	if err != nil {
		return nil, err
	}
	resp, err := f.send(req, "")
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	var names []string
	err = json.NewDecoder(io.LimitReader(resp.Body, folderRecordLimit)).Decode(&names)
	return names, err
}
func (f *CloudTransport) rootNames(ctx context.Context) ([]string, error) { return f.list(ctx, "root") }
func (f *CloudTransport) devices(ctx context.Context) ([]string, error) {
	if f.round == nil {
		return f.list(ctx, "devices")
	}
	var names []string
	for p := range f.round.heads {
		names = append(names, strings.TrimPrefix(p, "devices/"))
	}
	return names, nil
}
func (f *CloudTransport) open(ctx context.Context, p string) (io.ReadCloser, error) {
	if !validFolderPath(p) {
		return nil, errLineage
	}
	if f.round != nil && strings.HasPrefix(p, "devices/") {
		return f.fetchHead(ctx, p)
	}
	var tag string
	if f.round != nil && f.round.boot.body != nil && p == "objects/"+f.round.boot.hash {
		tag = `"` + f.round.boot.hash + `"`
	}
	resp, err := f.request(ctx, "GET", p, nil, tag)
	if err != nil {
		return nil, err
	}
	if resp.StatusCode == http.StatusNotModified {
		resp.Body.Close()
		// fetchRecord checks the digest on cached and downloaded bytes alike.
		return io.NopCloser(bytes.NewReader(f.round.boot.body)), nil
	}
	if !strings.HasPrefix(p, "objects/") {
		tag := resp.Header.Get("ETag")
		if tag == "" {
			resp.Body.Close()
			return nil, ErrChanged
		}
		if old := f.revisions[p]; old != "" && old != tag {
			resp.Body.Close()
			return nil, ErrChanged
		}
		f.revisions[p] = tag
	}
	return resp.Body, nil
}
func (f *CloudTransport) create(ctx context.Context, p string, b []byte) error {
	return f.write(ctx, p, bytes.NewReader(b), "*")
}
func (f *CloudTransport) put(ctx context.Context, p string, r io.Reader) error {
	tag := f.revisions[p]
	if tag == "" {
		tag = "*"
	}
	err := f.write(ctx, p, r, tag)
	if errors.Is(err, os.ErrExist) && strings.HasPrefix(p, "objects/") {
		return nil
	}
	return err
}
func (f *CloudTransport) write(ctx context.Context, p string, r io.Reader, tag string) error {
	if !validFolderPath(p) {
		return errLineage
	}
	var b []byte
	if f.round != nil && !strings.HasPrefix(p, "objects/") {
		var err error
		b, err = io.ReadAll(io.LimitReader(r, folderRecordLimit+1))
		if err != nil {
			return err
		}
		if int64(len(b)) > folderRecordLimit {
			return errLineage
		}
		r = bytes.NewReader(b)
	}
	body := r
	if _, ok := r.(*os.File); ok {
		body = io.NopCloser(r)
	}
	resp, err := f.request(ctx, "PUT", p, body, tag)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if !strings.HasPrefix(p, "objects/") {
		f.revisions[p] = resp.Header.Get("ETag")
		if f.round != nil {
			return f.observe(p, b, resp.Header.Get("X-Previous-Cursor"), resp.Header.Get("X-Cursor"))
		}
	}
	return nil
}
