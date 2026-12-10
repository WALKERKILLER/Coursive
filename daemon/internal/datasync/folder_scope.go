package datasync

import (
	"context"
	"crypto/sha256"
	"encoding/hex"

	"errors"
	"fmt"
	"os"
	"path/filepath"

	"regexp"
	"strings"
)

var tutorEventName = regexp.MustCompile("^[0-9a-f]{64}\\.json$")
var courseMemorySlug = regexp.MustCompile("^[a-z0-9][a-z0-9_-]{0,63}$")

func courseHash(id string) string {
	sum := sha256.Sum256([]byte(id))
	return hex.EncodeToString(sum[:24])
}

func courseMemoryName(id string) string {
	if courseMemorySlug.MatchString(id) && !strings.HasPrefix(id, "id-hash-") {
		return id + ".md"
	}
	return "id-hash-" + courseHash(id) + ".md"
}

// Non-course-tree files are namespaced by course in the exchange directory.
// Their working locations remain compatible with the existing app and agent.
func (s *Service) folderAbs(p string) (string, bool) {
	if strings.HasPrefix(p, "library/") {
		return s.Roots.Abs(p)
	}
	if !validFolderPath(p) {
		return "", false
	}
	parts := strings.Split(p, "/")
	if len(parts) == 3 && parts[0] == "course-data" && parts[2] == "metadata.json" {
		return filepath.Join(s.Roots.Data, "agent", "course-sessions", parts[1]+".json"), true
	}
	if len(parts) == 3 && parts[0] == "course-data" && (parts[2] == "memory.md" || parts[2] == "memory.md.edited") {
		return filepath.Join(s.Roots.Data, "agent", "bot", "memory", "courses", courseMemoryName(parts[1])+strings.TrimPrefix(parts[2], "memory.md")), true
	}
	if len(parts) != 4 || parts[0] != "course-data" {
		return "", false
	}
	switch parts[2] {
	case "tutor":
		if tutorEventName.MatchString(parts[3]) {
			return filepath.Join(s.Roots.Library, "workspaces", "course-tutor", "course-"+courseHash(parts[1]), parts[3]), true
		}
	case "quizzes":
		if strings.HasSuffix(parts[3], ".json") {
			return filepath.Join(s.Roots.Library, "quizzes", parts[3]), true
		}
	case "assistant":
		if strings.HasSuffix(parts[3], ".jsonl") {
			return filepath.Join(s.Roots.Data, "agent", "sessions", parts[3]), true
		}
	}
	return "", false
}

// The roots are user-selected paths. Treat their names literally.
func folderPaths(root, rel, suffix string) ([]string, error) {
	dir := filepath.Join(root, rel)
	if err := safeWorkingPath(dir, root); err != nil {
		return nil, err
	}
	entries, err := os.ReadDir(dir)
	if errors.Is(err, os.ErrNotExist) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	var paths []string
	for _, entry := range entries {
		if strings.HasSuffix(entry.Name(), suffix) {
			info, err := entry.Info()
			if err != nil {
				return nil, err
			}
			if !info.Mode().IsRegular() {
				return nil, fmt.Errorf("同步索引条目必须是常规文件：%s", entry.Name())
			}
			paths = append(paths, filepath.Join(dir, entry.Name()))
		}
	}
	return paths, nil
}

func safeWorkingPath(abs, root string) error {
	rel, e := filepath.Rel(root, abs)
	if e != nil || rel == ".." || strings.HasPrefix(rel, ".."+string(filepath.Separator)) {
		return errors.New("文件超出工作目录")
	}
	cur := root
	for _, part := range strings.Split(rel, string(filepath.Separator)) {
		cur = filepath.Join(cur, part)
		st, e := os.Lstat(cur)
		if os.IsNotExist(e) {
			continue
		}
		if e != nil {
			return e
		}
		if st.Mode()&os.ModeSymlink != 0 {
			return errors.New("同步目标不可包含符号链接")
		}
	}
	return nil
}

func folderPrivateData(p string) bool {
	return strings.HasPrefix(p, "course-data/") && (strings.Contains(p, "/assistant/") || strings.HasSuffix(p, "/metadata.json") || strings.HasSuffix(p, "/memory.md") || strings.HasSuffix(p, "/memory.md.edited"))
}
func (s *Service) folderSessionHeaders(ctx context.Context) (map[string]string, map[string]error, error) {
	paths, err := folderPaths(s.Roots.Data, filepath.Join("agent", "sessions"), ".jsonl")
	if err != nil {
		return nil, nil, err
	}
	headers, invalid := map[string]string{}, map[string]error{}
	for _, p := range paths {
		if err := ctx.Err(); err != nil {
			return nil, nil, err
		}
		id, err := folderSessionID(p)
		if err != nil {
			invalid[p] = err
		} else {
			headers[p] = id
		}
	}
	return headers, invalid, nil
}
