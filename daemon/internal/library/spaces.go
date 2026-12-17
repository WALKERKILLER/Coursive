package library

import (
	"context"
	"encoding/json"
	"errors"
	"os"
	"slices"
	"strings"

	"github.com/walkerkiller/coursive/daemon/internal/filecommit"
)

const PersonalSpace = "space:personal"

type TimelineMaterial struct {
	ID            string `json:"id"`
	Title         string `json:"title"`
	LectureID     string `json:"lectureId"`
	DefaultCanvas string `json:"defaultCanvas"`
}

type Space struct {
	ID            string             `json:"spaceId"`
	Title         string             `json:"title"`
	CourseID      string             `json:"courseId,omitempty"`
	Capabilities  []string           `json:"capabilities"`
	State         string             `json:"state"`
	Roots         []string           `json:"materialRoots"`
	Materials     []TimelineMaterial `json:"timelineMaterials"`
	Canvases      []string           `json:"canvases"`
	Conversations []string           `json:"conversations"`
	References    []string           `json:"linkedCanvases"`
}
type SpaceAction struct {
	Action  string `json:"action"`
	Canvas  string `json:"canvasId,omitempty"`
	Path    string `json:"path,omitempty"`
	Confirm bool   `json:"confirm,omitempty"`
}
type SessionOwner struct{ Course, Canvas string }
type ownership struct {
	States map[string]string `json:"states"`
	Owners map[string]string `json:"owners"`
}

func (l *Library) spaceData() (*os.Root, ownership, error) {
	var data ownership
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return nil, data, err
	}
	defer root.Close()
	dir, err := openMaterialDirectory(root, "spaces")
	if errors.Is(err, os.ErrNotExist) {
		return nil, ownership{map[string]string{}, map[string]string{}}, nil
	}
	if err != nil {
		return nil, data, err
	}
	b, err := dir.ReadFile("ownership.json")
	if errors.Is(err, os.ErrNotExist) {
		return dir, ownership{map[string]string{}, map[string]string{}}, nil
	}
	if err != nil || json.Unmarshal(b, &data) != nil || data.States == nil || data.Owners == nil {
		dir.Close()
		return nil, data, ErrStudyInvalid
	}
	for _, state := range data.States {
		if !slices.Contains([]string{"active", "archived", "trashed", "dissolved"}, state) {
			dir.Close()
			return nil, data, ErrStudyInvalid
		}
	}
	return dir, data, nil
}

// Spaces resolves all asset kinds against the same ownership snapshot.
// Reading a legacy library never rewrites its course or notebook manifests.
func (l *Library) Spaces(ctx context.Context, sessions map[string]SessionOwner, id string, a SpaceAction) ([]*Space, error) {
	l.spaceMu.Lock()
	defer l.spaceMu.Unlock()
	dir, d, err := l.spaceData()
	if err != nil {
		return nil, err
	}
	if dir != nil {
		defer dir.Close()
	}
	courses, err := l.Store.Courses(ctx)
	if err != nil {
		return nil, err
	}
	canvases, err := l.ListCanvases(ctx, "", "", 0)
	if err != nil {
		return nil, err
	}
	target := id == PersonalSpace
	for _, c := range courses {
		if id == "course:"+c.ID {
			target = true
		}
	}
	if (id != "" || a.Action != "") && !target {
		return nil, ErrStudyInvalid
	}
	if a.Action != "" && a.Action != "impact" {
		switch a.Action {
		case "moveMaterial":
			if id == PersonalSpace || (d.States[id] != "" && d.States[id] != "active") || !validMaterialPath(a.Path, false) {
				return nil, ErrStudyInvalid
			}
		case "moveCanvas":
			if (d.States[id] != "" && d.States[id] != "active") || !strings.HasPrefix(a.Canvas, "nb:") || !slices.ContainsFunc(canvases, func(c CanvasSummary) bool { return c.ID == a.Canvas }) {
				return nil, ErrStudyInvalid
			}
			d.Owners[a.Canvas] = id
		case "archive", "restore", "trash", "dissolve":
			if id == PersonalSpace || ((a.Action == "trash" || a.Action == "dissolve") && !a.Confirm) {
				return nil, ErrStudyInvalid
			}
			next := map[string]string{"archive": "archived", "restore": "active", "trash": "trashed", "dissolve": "dissolved"}[a.Action]
			if state := d.States[id]; state != "" && state != "active" && a.Action != "restore" && state != next {
				return nil, ErrStudyConflict
			}
			if a.Action != "dissolve" {
				d.States[id] = next
			}
		default:
			return nil, ErrStudyInvalid
		}
	}
	personal := &Space{ID: PersonalSpace, State: "active", Roots: []string{PersonalSpace}, Capabilities: []string{}}
	out := []*Space{personal}
	byID := map[string]*Space{PersonalSpace: personal}
	owner := func(key string) *Space {
		if s := byID[key]; s != nil && s.State != "dissolved" {
			return s
		}
		return personal
	}
	for _, c := range courses {
		key := "course:" + c.ID
		state := d.States[key]
		if state == "" {
			state = "active"
		}
		s := &Space{ID: key, Title: c.Title, CourseID: c.ID, State: state, Capabilities: []string{"course"}}
		byID[key] = s
		out = append(out, s)
		dest := owner(key)
		dest.Roots = append(dest.Roots, key)
		lectures, err := l.Store.Lectures(ctx, c.ID)
		if err != nil {
			return nil, err
		}
		for _, lec := range lectures {
			dest.Materials = append(dest.Materials, TimelineMaterial{"timeline:" + lec.ID, lec.Title, lec.ID, "lec:" + lec.ID})
		}
	}
	canvasOwners := map[string]*Space{}
	for _, c := range canvases {
		key := d.Owners[c.ID]
		if key == "" && len(c.PackIDs) > 0 {
			key = "course:" + c.PackIDs[0]
		}
		dest := owner(key)
		dest.Canvases = append(dest.Canvases, c.ID)
		canvasOwners[c.ID] = dest
		for _, pack := range c.PackIDs {
			if linked := byID["course:"+pack]; linked != nil && linked != dest {
				linked.References = append(linked.References, c.ID)
			}
		}
	}
	if a.Action == "impact" || a.Action == "trash" || a.Action == "dissolve" {
		if err := l.linkedCanvases(ctx, byID[id], canvases, canvasOwners); err != nil {
			return nil, err
		}
		// Return the affected IDs to the caller. The next read resolves
		// them under personal storage after the single commit below.
		if a.Action == "dissolve" {
			d.States[id] = "dissolved"
			byID[id].State = "dissolved"
		}
	}
	for sid, session := range sessions {
		dest := canvasOwners[session.Canvas]
		if dest == nil {
			dest = owner("course:" + session.Course)
		}
		dest.Conversations = append(dest.Conversations, sid)
	}
	for _, s := range out {
		slices.Sort(s.Conversations)
	}
	if a.Action == "moveMaterial" {
		// The rename is the only commit. No owner record is needed for a file.
		if err := l.movePersonalMaterial(ctx, id, a.Path); err != nil {
			return nil, err
		}
	} else if a.Action != "" && a.Action != "impact" {
		if err := ctx.Err(); err != nil {
			return nil, err
		}
		b, err := json.Marshal(d)
		if err != nil {
			return nil, err
		}
		if dir == nil {
			root, e := os.OpenRoot(l.Root)
			if e != nil {
				return nil, e
			}
			defer root.Close()
			dir, err = childMaterialDirectory(root, "spaces")
			if err != nil {
				return nil, err
			}
			defer dir.Close()
		}
		if err = filecommit.PrivateBytes(dir, "ownership.json", b); err != nil {
			return nil, err
		}
	}
	if id != "" {
		return []*Space{byID[id]}, nil
	}
	return out, nil
}

// Scan source references only for a lifecycle decision. Ordinary listing
// should not replay every canvas just to display the space picker.
func (l *Library) linkedCanvases(ctx context.Context, target *Space, canvases []CanvasSummary, owners map[string]*Space) error {
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return err
	}
	defer root.Close()
	lectures := map[string]bool{}
	for _, m := range target.Materials {
		lectures[m.LectureID] = true
	}
	for _, c := range canvases {
		if owners[c.ID] == target || slices.Contains(target.References, c.ID) {
			continue
		}
		if err := ctx.Err(); err != nil {
			return err
		}
		l.studyMu.Lock()
		ref, err := l.canvasRefLocked(ctx, root, c.ID)
		var doc StudyDocument
		if err == nil {
			doc, err = readStudy(root, ref.dir)
		}
		l.studyMu.Unlock()
		if err != nil {
			return err
		}
		for _, o := range doc.Objects {
			if lectures[o.SourceLectureID] || o.Origin != nil && owners[o.Origin.CanvasID] == target ||
				slices.ContainsFunc(o.Sources, func(a StudyAnchor) bool { return lectures[a.SourceLectureID] || owners[a.WorkspaceID] == target }) {
				target.References = append(target.References, c.ID)
				break
			}
		}
	}
	return nil
}
