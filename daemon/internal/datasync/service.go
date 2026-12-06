package datasync

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"log/slog"
	"maps"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/filecommit"
)

const (
	// ConflictDir keeps the losing copy of files changed on two devices.
	ConflictDir = ".sync-conflicts"
	// TrashDir keeps library files deleted on another device.
	TrashDir = ".sync-trash"

	receivedRefreshTimeout = 30 * time.Second
)

var (
	ErrBusy           = errors.New("正在同步或恢复数据，请稍候")
	ErrNotConfigured  = errors.New("尚未设置 WebDAV")
	errStoredPassword = errors.New("无法读取已保存的 WebDAV 密码，请重新填写")
	errConfigSave     = errors.New("同步设置未保存，请重试")
)

// Service owns backups and the WebDAV sync.
type Service struct {
	ApplyFiles func(func() error) error
	Roots      Roots
	App        string // version written into backups
	HC         *http.Client
	// State and MergeState carry the personal state kept in the index.
	State      func(ctx context.Context) ([]byte, error)
	MergeState func(ctx context.Context, b []byte) (bool, error)
	// Changed refreshes requested readers and returns the scopes that still need work.
	Changed          func(context.Context, RefreshScope) RefreshScope
	Publish          func(kind string, data any)
	Seal             func(string) (string, error)
	Unseal           func(string) (string, error)
	CourseState      func(context.Context, []string) ([]byte, error)
	MergeCourseState func(context.Context, []string, []byte) (bool, error)

	mu          sync.Mutex
	cfg         config
	pass        string
	loaded      bool
	newDevice   bool
	running     bool
	progress    *Progress
	pendingSync *pendingSync
	lastPoll    time.Time
	runMu       operationGate // serialize transfers and connection changes
	refreshMu   sync.Mutex    // serialize refresh with manual conflict application
}

type RefreshScope struct {
	Library   bool
	Assistant bool
}

// A confirmed operation can wait for its turn. Periodic sync only takes an
// immediately available slot. A waiting sender receives the released slot
// before the next nonblocking sender can acquire it.
type operationGate struct {
	once sync.Once
	slot chan struct{}
}

func (g *operationGate) channel() chan struct{} {
	g.once.Do(func() { g.slot = make(chan struct{}, 1) })
	return g.slot
}

func (g *operationGate) TryLock() bool {
	select {
	case g.channel() <- struct{}{}:
		return true
	default:
		return false
	}
}

func (g *operationGate) Unlock() { <-g.slot }

func (g *operationGate) acquire(ctx context.Context) error {
	select {
	case g.channel() <- struct{}{}:
		if err := ctx.Err(); err != nil {
			g.Unlock()
			return err
		}
		return nil
	case <-ctx.Done():
		return ctx.Err()
	}
}

// WithLibraryWrite keeps a local multi-file change out of an active sync or restore.
func (s *Service) WithLibraryWrite(write func() error) error {
	if !s.runMu.TryLock() {
		return ErrBusy
	}
	defer s.runMu.Unlock()
	return write()
}

// WaitForLibraryWrite lets a confirmed material operation follow a short sync
// round. Long-running syncs still return a retryable conflict.
func (s *Service) WaitForLibraryWrite(ctx context.Context, write func() error) error {
	wait, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()
	if err := s.runMu.acquire(wait); err != nil {
		if ctx.Err() != nil {
			return ctx.Err()
		}
		return ErrBusy
	}
	defer s.runMu.Unlock()
	return write()
}

type config struct {
	Kind               string           `json:"kind,omitempty"`
	LocalFolder        string           `json:"local_folder,omitempty"`
	CourseIDs          []string         `json:"course_ids,omitempty"`
	BridgeURL          string           `json:"bridge_url,omitempty"`
	BridgeToken        string           `json:"bridge_token_sealed,omitempty"`
	URL                string           `json:"url,omitempty"`
	User               string           `json:"user,omitempty"`
	Pass               string           `json:"pass_sealed,omitempty"`
	Folder             string           `json:"folder,omitempty"`
	Auto               bool             `json:"auto"`
	Media              bool             `json:"media"`
	DeviceID           string           `json:"device_id,omitempty"`
	Base               map[string]Entry `json:"base,omitempty"` // what both sides last agreed on
	StateHash          string           `json:"state_hash,omitempty"`
	Last               *Result          `json:"last,omitempty"`
	PendingLibraryRoot string           `json:"pending_library_refresh,omitempty"`
	PendingAssistant   bool             `json:"pending_assistant_refresh,omitempty"`
	Video              *bool            `json:"video,omitempty"`
}

func (c config) configured() bool {
	return c.URL != "" || c.Kind == "folder" && (c.LocalFolder != "" || c.BridgeURL != "")
}

// Settings are the user-editable part of the sync configuration.
type Settings struct {
	Kind        string   `json:"kind,omitempty"`
	LocalFolder string   `json:"local_folder,omitempty"`
	CourseIDs   []string `json:"course_ids,omitempty"`
	BridgeURL   string   `json:"bridge_url,omitempty"`
	BridgeToken string   `json:"bridge_token,omitempty"`
	URL         string   `json:"url"`
	User        string   `json:"user"`
	Pass        *string  `json:"password,omitempty"` // nil can reuse a password for this address and user
	Folder      string   `json:"folder"`
	Auto        bool     `json:"auto"`
	Media       bool     `json:"media"`
	Video       *bool    `json:"video,omitempty"`
}

type Progress struct {
	Step  string `json:"step"`
	Done  int    `json:"done"`
	Total int    `json:"total"`
	Bytes int64  `json:"bytes"`
}

type Result struct {
	At          int64    `json:"at"`
	Uploaded    int      `json:"uploaded"`
	Downloaded  int      `json:"downloaded"`
	Deleted     int      `json:"deleted"`
	Conflicts   int      `json:"conflicts"`
	Bytes       int64    `json:"bytes"`
	ConflictDir string   `json:"conflict_dir,omitempty"`
	Errors      []string `json:"errors,omitempty"`
	Error       string   `json:"error,omitempty"`
	Partial     bool     `json:"partial,omitempty"` // transfer or local refresh remains incomplete
}

type Status struct {
	Kind        string    `json:"kind"`
	LocalFolder string    `json:"local_folder,omitempty"`
	CourseIDs   []string  `json:"course_ids,omitempty"`
	Configured  bool      `json:"configured"`
	URL         string    `json:"url,omitempty"`
	User        string    `json:"user,omitempty"`
	HasPassword bool      `json:"has_password"`
	Folder      string    `json:"folder"`
	Auto        bool      `json:"auto"`
	Media       bool      `json:"media"`
	Device      string    `json:"device"`
	Files       int       `json:"files"`
	Running     bool      `json:"running"`
	Progress    *Progress `json:"progress,omitempty"`
	Last        *Result   `json:"last,omitempty"`
	Video       *bool     `json:"video,omitempty"`
}

func (s *Service) path() string { return filepath.Join(s.Roots.Data, "sync.json") }

func (s *Service) loadLocked() {
	if s.loaded {
		return
	}
	s.loaded = true
	if b, err := os.ReadFile(s.path()); err == nil {
		json.Unmarshal(b, &s.cfg)
	}
	if s.cfg.Pass != "" && s.Unseal != nil {
		if pass, err := s.Unseal(s.cfg.Pass); err == nil {
			s.pass = pass
		}
	}
	s.newDevice = s.cfg.DeviceID == ""
	if s.newDevice {
		var b [6]byte
		rand.Read(b[:])
		s.cfg.DeviceID = hex.EncodeToString(b[:])
	}
	if s.cfg.Folder == "" {
		s.cfg.Folder = "Coursive"
	}
}

// DeviceID identifies this installation in portable per-device records.
func (s *Service) DeviceID() string {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.loadLocked()
	if s.newDevice {
		s.saveLocked()
	}
	return s.cfg.DeviceID
}

func (s *Service) saveLocked() {
	_ = s.persistConfigLocked(s.cfg)
}

func (s *Service) persistConfigLocked(next config) error {
	b, err := json.MarshalIndent(next, "", "  ")
	if err == nil {
		err = os.MkdirAll(filepath.Dir(s.path()), 0755)
	}
	if err == nil {
		err = filecommit.WriteFile(s.path(), b, 0600)
	}
	if err != nil {
		slog.Warn("datasync: save settings failed", "err", err)
		return errConfigSave
	}
	s.newDevice = false
	return nil
}

func (s *Service) installConnectionLocked(next config, pass string) error {
	if err := s.persistConfigLocked(next); err != nil {
		return err
	}
	s.cfg, s.pass = next, pass
	s.resetAutomaticSyncLocked()
	return nil
}

func (s *Service) publish(kind string, data any) {
	if s.Publish != nil {
		s.Publish(kind, data)
	}
}

func (s *Service) pendingRefreshLocked() RefreshScope {
	return RefreshScope{
		Library:   s.cfg.PendingLibraryRoot == filepath.Clean(s.Roots.Library),
		Assistant: s.cfg.PendingAssistant,
	}
}

// RefreshFiles refreshes installed files and retries failed local work.
func (s *Service) RefreshFiles(ctx context.Context, arrived RefreshScope) RefreshScope {
	if s.Changed == nil {
		return RefreshScope{}
	}
	s.refreshMu.Lock()
	defer s.refreshMu.Unlock()
	s.mu.Lock()
	s.loadLocked()
	pending := s.pendingRefreshLocked()
	s.mu.Unlock()
	scope := RefreshScope{
		Library:   pending.Library || arrived.Library,
		Assistant: pending.Assistant || arrived.Assistant,
	}
	if scope == (RefreshScope{}) {
		return scope
	}
	checkRoots, err := s.Roots.retainIdentity()
	if err != nil {
		return scope
	}
	// Already installed files still need to be visible after cancellation.
	refresh, cancel := context.WithTimeout(context.WithoutCancel(ctx), receivedRefreshTimeout)
	defer cancel()
	failed := s.Changed(refresh, scope)
	if failed == pending || checkRoots() != nil {
		return failed
	}
	s.mu.Lock()
	if failed.Library {
		s.cfg.PendingLibraryRoot = filepath.Clean(s.Roots.Library)
	} else if pending.Library {
		s.cfg.PendingLibraryRoot = ""
	}
	s.cfg.PendingAssistant = failed.Assistant
	s.saveLocked()
	s.mu.Unlock()
	return failed
}

// deviceName labels this device in the remote manifest and in backups;
// the Android app passes the phone's model since the guest has no hostname.
func (s *Service) deviceName() string {
	if d := os.Getenv("COURSIVE_DEVICE"); d != "" {
		return d
	}
	h, _ := os.Hostname()
	return h
}

func (s *Service) Status() Status {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.loadLocked()
	c := s.cfg
	kind := c.Kind
	if kind == "" {
		kind = "webdav"
	}
	return Status{Kind: kind, LocalFolder: c.LocalFolder, CourseIDs: c.CourseIDs, Configured: c.configured(), URL: c.URL, User: c.User, HasPassword: c.Pass != "", Folder: c.Folder,
		Auto: c.Auto, Media: c.Media, Video: c.Video, Device: s.deviceName(), Files: len(c.Base), Running: s.running,
		Progress: s.progress, Last: c.Last}
}

// normalize checks a WebDAV address and folder.
func normalize(raw, folder string) (string, string, error) {
	u, err := url.Parse(strings.TrimSpace(raw))
	if err != nil || (u.Scheme != "https" && u.Scheme != "http") || u.Host == "" {
		return "", "", errors.New("请填写以 https:// 或 http:// 开头的 WebDAV 地址")
	}
	for _, segment := range strings.Split(u.EscapedPath(), "/") {
		decoded, _ := url.PathUnescape(segment)
		if decoded != segment && (decoded == "." || decoded == "..") {
			return "", "", errors.New("WebDAV 地址不能包含转义的路径跳转")
		}
	}
	// Resolve literal dot segments without treating an escaped slash as a
	// separator. The credential key and outgoing request share this URL.
	u = (&url.URL{}).ResolveReference(u)
	escaped := u.EscapedPath()
	if !strings.HasSuffix(escaped, "/") {
		escaped += "/"
	}
	u.Path, _ = url.PathUnescape(escaped)
	u.RawPath = escaped
	u.RawQuery, u.Fragment, u.User, u.ForceQuery = "", "", nil, false
	folder = strings.Trim(strings.ReplaceAll(strings.TrimSpace(folder), "\\", "/"), "/")
	if folder == "" {
		folder = "Coursive"
	}
	for _, seg := range strings.Split(folder, "/") {
		if seg == "" || seg == "." || seg == ".." {
			return "", "", errors.New("同步目录名称不正确")
		}
	}
	return u.String(), folder, nil
}

func (s *Service) client(rawURL, folder, user, pass string) (*Client, error) {
	u, err := url.Parse(rawURL)
	if err != nil {
		return nil, err
	}
	dir := strings.TrimSuffix(u.String(), "/") + "/"
	if folder != "" {
		segs := strings.Split(folder, "/")
		for i, seg := range segs {
			segs[i] = url.PathEscape(seg)
		}
		dir += strings.Join(segs, "/") + "/"
	}
	base, err := url.Parse(dir)
	if err != nil {
		return nil, err
	}
	hc := s.HC
	if hc == nil {
		hc = &http.Client{Transport: &http.Transport{Proxy: http.ProxyFromEnvironment, ResponseHeaderTimeout: time.Minute}}
	}
	return &Client{Base: base, User: user, Pass: pass, HC: hc}, nil
}

// Saved credentials belong to the normalized base address and account.
func (s *Service) webdavPassword(address, user string, supplied *string) (string, error) {
	if supplied != nil {
		return *supplied, nil
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	s.loadLocked()
	if s.cfg.URL == address && s.cfg.User == user {
		if s.cfg.Pass != "" && s.pass == "" {
			return "", errStoredPassword
		}
		return s.pass, nil
	}
	return "", nil
}

// Configure checks and installs a connection between sync and restore rounds.
func (s *Service) Configure(ctx context.Context, in Settings) (Status, error) {
	if err := ctx.Err(); err != nil {
		return Status{}, err
	}
	if !s.runMu.TryLock() {
		return Status{}, ErrBusy
	}
	defer s.runMu.Unlock()
	if in.Kind == "folder" {
		return s.configureFolder(ctx, in)
	}
	if in.Kind != "" && in.Kind != "webdav" {
		return Status{}, errors.New("不支持的同步方式")
	}
	addr, folder, err := normalize(in.URL, in.Folder)
	if err != nil {
		return Status{}, err
	}
	user := strings.TrimSpace(in.User)
	pass, err := s.webdavPassword(addr, user, in.Pass)
	if err != nil {
		return Status{}, err
	}
	root, err := s.client(addr, "", user, pass)
	if err != nil {
		return Status{}, err
	}
	if err := root.Check(ctx); err != nil {
		return Status{}, err
	}
	if err := root.MkdirAll(ctx, folder); err != nil {
		return Status{}, err
	}
	dir, err := s.client(addr, folder, user, pass)
	if err != nil {
		return Status{}, err
	}
	if err := dir.CheckWrite(ctx, "state/write-check"); err != nil {
		return Status{}, err
	}
	sealed := ""
	if pass != "" {
		if s.Seal == nil {
			return Status{}, errors.New("无法安全保存密码")
		}
		if sealed, err = s.Seal(pass); err != nil {
			return Status{}, err
		}
	}
	s.mu.Lock()
	s.loadLocked()
	next := s.cfg
	if next.Kind == "folder" || next.URL != addr || next.Folder != folder || next.User != user {
		// Folder manifests and WebDAV manifests acknowledge different file sets.
		next.Base, next.StateHash, next.Last = nil, "", nil
	} else if next.Media && !in.Media {
		// Media now stay out of the sync: forget them so they are never
		// read as deleted on this device.
		next.Base = maps.Clone(next.Base)
		for p := range next.Base {
			if IsMedia(p) {
				delete(next.Base, p)
			}
		}
	}
	next.URL, next.User, next.Pass, next.Folder = addr, user, sealed, folder
	next.Kind, next.LocalFolder, next.CourseIDs, next.BridgeURL, next.BridgeToken = "webdav", "", nil, "", ""
	next.Auto, next.Media = in.Auto, in.Media
	err = s.installConnectionLocked(next, pass)
	s.mu.Unlock()
	if err != nil {
		return Status{}, err
	}
	s.publish("sync_changed", map[string]string{"what": "configure"})
	return s.Status(), nil
}

// SetAuto turns automatic sync on or off without checking the account.
func (s *Service) SetAuto(auto bool) (Status, error) {
	s.mu.Lock()
	s.loadLocked()
	next := s.cfg
	next.Auto = auto
	if err := s.persistConfigLocked(next); err != nil {
		s.mu.Unlock()
		return Status{}, err
	}
	s.cfg = next
	if !auto {
		s.cancelPendingSyncLocked()
	}
	s.mu.Unlock()
	return s.Status(), nil
}

// Disconnect forgets the account between rounds. Files on both sides stay.
func (s *Service) Disconnect() error {
	if !s.runMu.TryLock() {
		return ErrBusy
	}
	defer s.runMu.Unlock()
	s.mu.Lock()
	s.loadLocked()
	next := config{
		DeviceID: s.cfg.DeviceID, Folder: "Coursive", PendingLibraryRoot: s.cfg.PendingLibraryRoot,
		PendingAssistant: s.cfg.PendingAssistant,
	}
	err := s.installConnectionLocked(next, "")
	s.mu.Unlock()
	if err != nil {
		return err
	}
	s.publish("sync_changed", map[string]string{"what": "disconnect"})
	return nil
}

func (s *Service) setProgress(p *Progress) {
	s.mu.Lock()
	s.progress = p
	s.mu.Unlock()
	if p != nil {
		s.publish("sync_progress", p)
	}
}
