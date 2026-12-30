// Package displayprofile defines the portable display profile shared by the API,
// folder exchange and backups. Paths inside it are single content-addressed names.
package displayprofile

import (
	"bytes"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"regexp"
	"slices"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"

	"github.com/walkerkiller/coursive/daemon/internal/vault"
)

const (
	Document             = "profile.json"
	AdoptedVersion int64 = 1
	AvatarLimit          = 4 << 20
	DocumentLimit        = 16 << 10
)

type Profile struct {
	Nickname   string   `json:"nickname"`
	Kind       string   `json:"kind"`
	Value      string   `json:"value"`
	Tone       int      `json:"tone"`
	Frame      string   `json:"frame"`
	ShowQuote  bool     `json:"show_quote"`
	QuoteTypes []string `json:"quote_types"`
	UpdatedAt  int64    `json:"updated_at"`
}

func Default() Profile {
	return Profile{Kind: "initial", Frame: "circle", ShowQuote: true, QuoteTypes: []string{"d", "i", "k"}}
}

var avatarName = regexp.MustCompile(`^avatar-[0-9a-f]{64}\.(png|jpg|gif|webp)$`)

func Allowed(name string) bool { return name == Document || avatarName.MatchString(name) }
func Limit(name string) int64 {
	if name == Document {
		return DocumentLimit
	}
	return AvatarLimit
}

func Decode(b []byte) (Profile, error) {
	return decode(b, true)
}

func decode(b []byte, strict bool) (Profile, error) {
	var p Profile
	if len(b) > DocumentLimit {
		return p, errors.New("资料超过大小上限")
	}
	d := json.NewDecoder(bytes.NewReader(b))
	if strict {
		d.DisallowUnknownFields()
	}
	if err := d.Decode(&p); err != nil {
		return p, err
	}
	if d.Decode(new(any)) != io.EOF {
		return p, errors.New("资料含多余内容")
	}
	return p, p.Validate()
}
func (p Profile) Validate() error {
	if utf8.RuneCountInString(p.Nickname) > 24 || strings.IndexFunc(p.Nickname, unicode.IsControl) >= 0 || p.Tone < 0 || p.Tone > 9 || !slices.Contains([]string{"circle", "squircle", "cookie", "flower"}, p.Frame) {
		return errors.New("昵称、色调或头像框无效")
	}
	if p.UpdatedAt < 0 || p.UpdatedAt > time.Now().Add(24*time.Hour).UnixMilli() {
		return errors.New("资料时间无效")
	}
	if p.QuoteTypes == nil || len(p.QuoteTypes) > 12 {
		return errors.New("寄语分类无效")
	}
	seen := map[string]bool{}
	for _, v := range p.QuoteTypes {
		if len(v) != 1 || v[0] < 'a' || v[0] > 'l' || seen[v] {
			return errors.New("寄语分类无效")
		}
		seen[v] = true
	}
	if strings.IndexFunc(p.Value, unicode.IsControl) >= 0 {
		return errors.New("头像内容无效")
	}
	switch p.Kind {
	case "initial":
		if p.Value == "" {
			return nil
		}
	case "emoji", "art":
		if p.Value != "" && utf8.RuneCountInString(p.Value) <= 128 {
			return nil
		}
	case "file":
		if avatarName.MatchString(p.Value) {
			return nil
		}
	case "url":
		u, err := url.Parse(p.Value)
		if len(p.Value) <= 2048 && err == nil && (u.Scheme == "https" || u.Scheme == "http") && u.Hostname() != "" && u.User == nil {
			return nil
		}
	}
	return errors.New("头像类型或内容无效")
}

func ImageName(b []byte) (name, mime string, err error) {
	if len(b) == 0 || len(b) > AvatarLimit {
		return "", "", errors.New("头像大小必须介于 1 字节与 4 MiB 之间")
	}
	mime = http.DetectContentType(b)
	ext := map[string]string{"image/png": "png", "image/jpeg": "jpg", "image/gif": "gif", "image/webp": "webp"}[mime]
	if ext == "" {
		return "", "", errors.New("头像必须是 PNG、JPEG、GIF 或 WebP 图片")
	}
	return fmt.Sprintf("avatar-%x.%s", sha256.Sum256(b), ext), mime, nil
}
func ValidateFile(name string, b []byte) (Profile, error) {
	if name == Document {
		p, err := decode(b, false)
		if err == nil && p.UpdatedAt == 0 {
			err = errors.New("已存储的资料缺少时间戳")
		}
		return p, err
	}
	expected, _, err := ImageName(b)
	if err != nil || name != expected {
		return Profile{}, errors.New("头像名称、内容哈希与图片格式不匹配")
	}
	return Profile{}, nil
}
func Read(r io.Reader, name string) ([]byte, Profile, error) {
	b, err := io.ReadAll(io.LimitReader(r, Limit(name)+1))
	if err != nil {
		return nil, Profile{}, err
	}
	p, err := ValidateFile(name, b)
	return b, p, err
}

// ReadLocal verifies the identity of the opened file and refuses symbolic links.
func ReadLocal(path, name string) ([]byte, Profile, error) {
	// Staged sync files use a digest for the leaf, separate from the logical name.
	if !Allowed(name) {
		return nil, Profile{}, errors.New("资料文件类型或大小无效")
	}
	dir, leaf, err := vault.ExternalParent(path)
	if err != nil {
		return nil, Profile{}, err
	}
	defer dir.Close()
	fi, err := dir.Lstat(leaf)
	if err != nil {
		return nil, Profile{}, err
	}
	if !fi.Mode().IsRegular() || fi.Size() > Limit(name) {
		return nil, Profile{}, errors.New("资料文件类型或大小无效")
	}
	f, err := dir.Open(leaf)
	if err != nil {
		return nil, Profile{}, err
	}
	defer f.Close()
	pinned, err := f.Stat()
	if err != nil || !os.SameFile(fi, pinned) {
		return nil, Profile{}, errors.New("资料文件已替换")
	}
	return Read(f, name)
}
