package datasync

import (
	"bufio"
	"bytes"
	dp "github.com/walkerkiller/coursive/daemon/internal/displayprofile"

	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"
)

const (
	folderObjectLimit int64 = 4 << 30
	folderStageLimit  int64 = 8 << 30
	folderRecordLimit int64 = 32 << 20
)

// Bound the complete incoming generation, including conflict backups, before
// opening objects. Hash aliases must agree on size and count only once.
func validateFolderTransfer(entries map[string]folderEntry, local map[string]string) error {
	sizes := map[string]int64{}
	counted := map[string]bool{}
	var total int64
	add := func(e Entry, needed bool, limit int64) error {
		if e.Size < 0 || e.Size > limit {
			return fmt.Errorf("同步对象大小无效或超过 %d MiB，请缩小同步范围", limit>>20)
		}
		if len(e.Hash) != 64 {
			return errors.New("文件哈希无效")
		}
		if _, err := hex.DecodeString(e.Hash); err != nil {
			return errors.New("文件哈希无效")
		}
		if old, ok := sizes[e.Hash]; ok {
			if old != e.Size {
				return errors.New("相同同步对象的大小不一致")
			}
		}
		sizes[e.Hash] = e.Size
		if needed && !counted[e.Hash] {
			if e.Size > folderStageLimit-total {
				return errors.New("本轮同步暂存量超过 8 GiB，请缩小同步范围或关闭媒体同步")
			}
			total += e.Size
			counted[e.Hash] = true
		}
		return nil
	}
	for p, v := range entries {
		limit := folderObjectLimit
		name := filepath.Base(p)
		if strings.HasPrefix(p, "data/"+blobs) || strings.Contains(p, "/study-assets/chat-attachments/") {
			limit = 20 << 20
			if v.Deleted == 0 && name != v.Hash {
				return errors.New("附件内容与标识不一致")
			}
		}
		if strings.HasPrefix(p, "data/profile/") {
			limit = dp.Limit(name)
			if name != dp.Document && v.Deleted == 0 && !strings.HasPrefix(name, "avatar-"+v.Hash+".") {
				return errors.New("头像名称与内容哈希不匹配")
			}
		}
		if name == "course.json" || name == "lecture.json" || name == "metadata.json" || strings.Contains(p, "/quizzes/") {
			limit = folderRecordLimit
		}
		if strings.HasPrefix(p, "library/workspaces/course-tutor/course-") && tutorEventName.MatchString(name) {
			limit = folderRecordLimit
			if v.Deleted == 0 && name != v.Hash+".json" {
				return errors.New("伴学保存点与内容哈希不匹配")
			}
			for _, op := range v.Frontier {
				if op.Hash == v.Hash && op.Deleted == 0 {
					continue
				}
				return errors.New("不可变伴学保存点出现内容冲突")
			}
		}
		if strings.HasPrefix(p, "data/agent/bot/memory/courses/") && strings.HasSuffix(p, ".md") {
			limit = 16 * 1024
		}
		if strings.HasPrefix(p, "data/agent/bot/memory/courses/") && strings.HasSuffix(p, ".md.edited") {
			limit = 32
		}
		if v.Deleted == 0 {
			if err := add(v.Entry, v.Hash != local[p], limit); err != nil {
				return err
			}
		}
		for _, op := range v.Frontier {
			a := op.Entry
			if a.Deleted != 0 {
				continue
			}
			if err := add(a, true, limit); err != nil {
				return err
			}
		}
	}
	return nil
}

// ReadFolderIndex reads a bounded JSON object, preserving missing-file errors.
func ReadFolderIndex(p string, v any) (err error) {
	defer func() {
		if err != nil {
			err = fmt.Errorf("读取同步索引 %s：%w", p, err)
		}
	}()
	f, err := os.Open(p)
	if err != nil {
		return err
	}
	defer f.Close()
	b, err := io.ReadAll(io.LimitReader(f, folderRecordLimit+1))
	if err != nil {
		return err
	}
	if int64(len(b)) > folderRecordLimit {
		return errors.New("同步索引文档超过 32 MiB")
	}
	b = bytes.TrimSpace(b)
	if len(b) == 0 || b[0] != '{' {
		return errors.New("同步索引必须是 JSON 对象，不能是 null 或数组")
	}
	if !json.Valid(b) {
		return errors.New("同步索引文档格式无效")
	}
	decoder := json.NewDecoder(bytes.NewReader(b))
	decoder.UseNumber()
	return decoder.Decode(v)
}

func folderSessionID(p string) (id string, err error) {
	defer func() {
		if err != nil {
			err = fmt.Errorf("读取助手会话 %s：%w", p, err)
		}
	}()
	f, err := os.Open(p)
	if err != nil {
		return "", err
	}
	defer f.Close()
	scan := bufio.NewScanner(f)
	scan.Buffer(make([]byte, 4096), 1<<20)
	var h struct {
		Type string `json:"type"`
		ID   string `json:"id"`
	}
	if !scan.Scan() || json.Unmarshal(scan.Bytes(), &h) != nil || h.Type != "session" || h.ID == "" {
		return "", errors.New("助手会话头无效，无法确认归属")
	}
	return h.ID, nil
}

// ReadFolderSessionMetadata rejects missing/null entries instead of treating
// a damaged ownership index as instructions to release sessions.
func ReadFolderSessionMetadata(p string) (map[string]map[string]any, error) {
	entries := map[string]map[string]any{}
	if err := ReadFolderIndex(p, &entries); err != nil {
		return nil, err
	}
	for id, v := range entries {
		if id == "" || v == nil {
			return nil, fmt.Errorf("会话索引条目无效：%s", p)
		}
	}
	return entries, nil
}

// Both documents participate in a cross-file identity constraint.
type indexConflict struct {
	left, right, message string
}

func (e *indexConflict) Error() string { return fmt.Sprintf("%s：%s, %s", e.message, e.left, e.right) }

// Validate the projected library before installing its first file. The source
// is either the verified staging object or the existing device file.
func validateIndexes(files map[string]folderEntry, source func(string) string) error {
	courses := map[string]string{}
	lectures := map[string]string{}
	sessions := map[string]string{}
	for p, e := range files {
		if e.Deleted != 0 {
			continue
		}
		abs := source(p)
		parts := strings.Split(p, "/")
		switch {
		case p == "data/profile/profile.json":
			_, profile, err := dp.ReadLocal(abs, dp.Document)
			if err != nil {
				return fmt.Errorf("%s: %w", p, err)
			}
			if profile.Kind == "file" {
				image := "data/profile/" + profile.Value
				if asset, ok := files[image]; !ok || asset.Deleted != 0 {
					return &indexConflict{p, image, "资料所引用的头像尚未到达"}
				}
			}
		case p == "data/agent/sessions-meta.json":
			if _, err := ReadFolderSessionMetadata(abs); err != nil {
				return fmt.Errorf("%s: %w", p, err)
			}
		case strings.HasPrefix(p, "data/agent/sessions/") && strings.HasSuffix(p, ".jsonl"):
			id, err := folderSessionID(abs)
			if err != nil {
				return fmt.Errorf("%s: %w", p, err)
			}
			if old, exists := sessions[id]; exists {
				return &indexConflict{old, p, "会话标识重复"}
			}
			sessions[id] = p
		case strings.HasPrefix(p, "library/quizzes/") && strings.HasSuffix(p, ".json"):
			var doc map[string]json.RawMessage
			if err := ReadFolderIndex(abs, &doc); err != nil {
				return fmt.Errorf("%s: %w", p, err)
			}
		case len(parts) >= 4 && parts[0] == "library" && parts[1] == "courses":
			if (len(parts) != 4 || parts[3] != "course.json") && parts[len(parts)-1] != "lecture.json" {
				continue
			}
			var doc struct {
				ID       string
				CourseID string `json:"course_id"`
			}
			if err := ReadFolderIndex(abs, &doc); err != nil {
				return fmt.Errorf("%s: %w", p, err)
			}
			if parts[3] == "course.json" {
				courses[parts[2]] = doc.ID
			} else {
				lectures[p] = doc.CourseID
			}
		}
	}
	for p, id := range lectures {
		if course := courses[strings.Split(p, "/")[2]]; course != "" && id != "" && course != id {
			return &indexConflict{"library/courses/" + strings.Split(p, "/")[2] + "/course.json", p, "课次与目录中的课程标识不一致"}
		}
	}
	return nil
}
