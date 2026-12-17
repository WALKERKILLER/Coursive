package library

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"github.com/walkerkiller/coursive/daemon/internal/vault"
	"io"
	"os"
	"path"
	"strings"

	"github.com/walkerkiller/coursive/daemon/internal/canvas"
	"github.com/walkerkiller/coursive/daemon/internal/canvasfiles"
	"github.com/walkerkiller/coursive/daemon/internal/store"
	"github.com/walkerkiller/coursive/daemon/internal/vault/filecommit"
)

const skillMarkdownOwnershipFile = ".coursive-materials.json"
const skillMarkdownSchema = "coursive/skill-markdown@1"

type skillMarkdownRevision struct {
	Published string `json:"published,omitempty"`
	Pending   string `json:"pending,omitempty"`
}

func (r skillMarkdownRevision) owns(digest string) bool {
	return digest != "" && (digest == r.Published || digest == r.Pending)
}

type skillMarkdownOwnership struct {
	Schema    string                           `json:"schema"`
	CourseID  string                           `json:"course_id"`
	LectureID string                           `json:"sub_id"`
	Files     map[string]skillMarkdownRevision `json:"files"`
}

func readSkillMarkdownOwnership(ctx context.Context, raw *os.Root, course, lecture string) (skillMarkdownOwnership, error) {
	out := skillMarkdownOwnership{Schema: skillMarkdownSchema, CourseID: course, LectureID: lecture, Files: make(map[string]skillMarkdownRevision)}
	f, err := canvas.OpenRootedRegularFile(raw, skillMarkdownOwnershipFile)
	if errors.Is(err, os.ErrNotExist) {
		return out, nil
	}
	if err != nil {
		return out, err
	}
	defer f.Close()
	data, err := canvas.ReadMaterialBytes(ctx, f, 2<<20)
	if err != nil {
		return out, err
	}
	out = skillMarkdownOwnership{}
	if err := json.Unmarshal(data, &out); err != nil || out.Schema != skillMarkdownSchema || out.CourseID != course || out.LectureID != lecture || out.Files == nil {
		return out, fmt.Errorf("%w：无法确认课件导出目录的归属 %q", ErrStudyConflict, skillMarkdownOwnershipFile)
	}
	for name, revision := range out.Files {
		if !canvasfiles.PortablePath(name) || path.Base(name) != name || !strings.HasSuffix(name, ".md") ||
			!skillMarkdownDigest(revision.Published) || !skillMarkdownDigest(revision.Pending) || revision == (skillMarkdownRevision{}) {
			return out, fmt.Errorf("%w：课件导出记录无效 %q", ErrStudyConflict, name)
		}
	}
	return out, nil
}

func skillMarkdownDigest(s string) bool {
	if s == "" {
		return true
	}
	sum, err := hex.DecodeString(s)
	return err == nil && len(sum) == 32
}

func exportSkillMarkdown(ctx context.Context, source, raw, dest *os.Root, ownership *skillMarkdownOwnership, a store.Asset, name string) (bool, error) {
	meta := CoursewareInfo(a)
	f, _, err := meta.OpenParsedMarkdown(ctx, source, a.Path)
	revision := ownership.Files[name]
	switch {
	case errors.Is(err, ErrCoursewareUnparsed), errors.Is(err, ErrCoursewareUnverified):
		return false, nil
	case errors.Is(err, ErrCoursewareStale):
		if revision != (skillMarkdownRevision{}) {
			return false, nil
		}
		// Older exports can still recognize an unchanged copy of this exact result.
		stale, err := meta.openParsedMarkdown(source, a.Path)
		if err != nil {
			return false, err
		}
		defer stale.Close()
		digest, _, err := hashCourseFile(ctx, stale)
		if err != nil {
			return false, err
		}
		return false, removeOwnedSkillMarkdown(ctx, dest, name, skillMarkdownRevision{Published: digest})
	case errors.Is(err, os.ErrNotExist):
		if revision != (skillMarkdownRevision{}) {
			return false, nil
		}
		if _, err := dest.Lstat(name); errors.Is(err, os.ErrNotExist) {
			return false, nil
		} else if err != nil {
			return false, err
		}
		return false, fmt.Errorf("%w：无法核对已导出的课件 Markdown %q", ErrStudyConflict, name)
	case err != nil:
		return false, err
	}
	defer f.Close()

	want, _, err := hashCourseFile(ctx, f)
	if err != nil {
		return false, err
	}
	current, info, err := readExportedSkillMarkdown(ctx, dest, name)
	if err != nil {
		return false, err
	}
	if current == want {
		if revision.owns(current) && revision != (skillMarkdownRevision{Published: want}) {
			ownership.Files[name] = skillMarkdownRevision{Published: want}
			if err := writeRootedJSON(raw, skillMarkdownOwnershipFile, ownership); err != nil {
				return false, err
			}
		}
		return true, nil
	}
	if current != "" && !revision.owns(current) {
		return false, fmt.Errorf("%w：课件 Markdown 已修改或归属未记录 %q，请移到其他位置后重试", ErrStudyConflict, name)
	}

	if _, err := f.Seek(0, io.SeekStart); err != nil {
		return false, err
	}
	stage := ".skill-markdown-" + rand.Text() + ".tmp"
	if err := filecommit.Replace(dest, stage, canvas.CourseFileReader{Ctx: ctx, File: f}, 0o644); err != nil {
		return false, err
	}
	defer vault.At(dest).Remove(stage)
	staged, _, err := readExportedSkillMarkdown(ctx, dest, stage)
	if err != nil {
		return false, err
	}
	if staged != want {
		return false, canvas.FileChanged(meta.Parse.MD)
	}

	// Both digests survive an interrupted publication. A later export checks
	// the actual file before treating either revision as generated.
	ownership.Files[name] = skillMarkdownRevision{Published: current, Pending: want}
	if err := writeRootedJSON(raw, skillMarkdownOwnershipFile, ownership); err != nil {
		return false, err
	}
	if err := ctx.Err(); err != nil {
		return false, err
	}
	if info == nil {
		err = filecommit.MoveNew(dest, stage, name)
	} else if err = checkExportedSkillMarkdown(dest, name, info); err == nil {
		err = vault.At(dest).Rename(stage, name)
	}
	if err != nil {
		return false, err
	}
	ownership.Files[name] = skillMarkdownRevision{Published: want}
	return true, writeRootedJSON(raw, skillMarkdownOwnershipFile, ownership)
}

func readExportedSkillMarkdown(ctx context.Context, dir *os.Root, name string) (string, os.FileInfo, error) {
	f, err := canvas.OpenRootedRegularFile(dir, name)
	if errors.Is(err, os.ErrNotExist) {
		return "", nil, nil
	}
	if errors.Is(err, ErrStudyInvalid) {
		return "", nil, fmt.Errorf("%w：导出的课件 Markdown 路径已被占用 %q", ErrStudyConflict, name)
	}
	if err != nil {
		return "", nil, err
	}
	defer f.Close()
	info, err := f.Stat()
	if err != nil {
		return "", nil, err
	}
	digest, _, err := hashCourseFile(ctx, f)
	if err != nil {
		return "", nil, err
	}
	return digest, info, checkExportedSkillMarkdown(dir, name, info)
}

func checkExportedSkillMarkdown(dir *os.Root, name string, info os.FileInfo) error {
	current, err := dir.Lstat(name)
	if err != nil || !os.SameFile(info, current) || info.Size() != current.Size() || !info.ModTime().Equal(current.ModTime()) {
		return canvas.FileChanged(name)
	}
	return nil
}

func removeOwnedSkillMarkdown(ctx context.Context, dir *os.Root, name string, revision skillMarkdownRevision) error {
	current, info, err := readExportedSkillMarkdown(ctx, dir, name)
	if err != nil || info == nil {
		return err
	}
	if !revision.owns(current) {
		return fmt.Errorf("%w：已修改的导出课件 Markdown 已保留 %q，请移到其他位置后重试", ErrStudyConflict, name)
	}
	if err := ctx.Err(); err != nil {
		return err
	}
	return vault.At(dir).Remove(name)
}
