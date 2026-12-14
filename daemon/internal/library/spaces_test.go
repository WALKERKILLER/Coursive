package library

import (
	"context"
	"crypto/rand"
	"errors"
	"os"
	"reflect"
	"strings"
	"testing"
)

func TestPersonalIsWritableWithoutCourses(t *testing.T) {
	l, _ := openLib(t)
	ctx := context.Background()
	s, err := l.Spaces(ctx, nil, "", SpaceAction{})
	if err != nil || len(s) != 1 || s[0].ID != PersonalSpace {
		t.Fatal(s, err)
	}
	if _, err = l.UploadFolderMaterial(ctx, PersonalSpace, "notes.pdf", strings.NewReader("content")); err != nil {
		t.Fatal(err)
	}
	items, err := l.CanvasFolder(ctx, PersonalSpace, "")
	if err != nil || len(items.Items) != 1 || items.Items[0].Size != 7 {
		t.Fatal(items, err)
	}
}

func TestSpaceProjectionSurvivesInterruptedMigration(t *testing.T) {
	l, _ := reviewFixture(t)
	ctx := context.Background()
	nb, err := l.CreateCanvas(ctx, "legacy", nil)
	if err != nil {
		t.Fatal(err)
	}
	linked, err := l.CreateCanvas(ctx, "linked", []string{"os"})
	if err != nil {
		t.Fatal(err)
	}
	sessions := map[string]SessionOwner{"s": {Canvas: nb.ID}, "course": {Course: "os"}}
	query := func(id, action, canvas string) *Space {
		t.Helper()
		spaces, err := l.Spaces(ctx, sessions, id, SpaceAction{Action: action, Canvas: canvas, Confirm: true})
		if err != nil {
			t.Fatal(err)
		}
		return spaces[0]
	}
	const course = "course:os"
	if p := query(PersonalSpace, "", ""); len(p.Canvases) != 1 || p.Canvases[0] != nb.ID {
		t.Fatal(p)
	}
	query(PersonalSpace, "moveCanvas", linked.ID)
	first := query(course, "moveCanvas", nb.ID)
	if len(first.References) != 1 || len(first.Materials) == 0 || len(first.Conversations) != 2 {
		t.Fatal(first)
	}
	if err := os.WriteFile(l.Abs("spaces/.publish-"+rand.Text()+".tmp"), []byte("{"), 0600); err != nil {
		t.Fatal(err)
	}
	l, err = Open(l.Root, l.Store)
	if err != nil {
		t.Fatal(err)
	}
	if next := query(course, "", ""); !reflect.DeepEqual(first, next) {
		t.Fatal(next)
	}
	if next := query(course, "moveCanvas", nb.ID); !reflect.DeepEqual(first, next) {
		t.Fatal(next)
	}
	if _, err := l.Spaces(ctx, nil, course, SpaceAction{Action: "trash"}); err == nil {
		t.Fatal("missing confirmation")
	}
	for _, action := range []string{"trash", "restore", "archive", "restore", "dissolve"} {
		query(course, action, "")
	}
	if p := query(PersonalSpace, "", ""); len(p.Canvases) != 2 || len(p.Roots) != 2 || len(p.Conversations) != 2 || len(p.Materials) == 0 {
		t.Fatal(p)
	}
	if restored := query(course, "restore", ""); !reflect.DeepEqual(first, restored) {
		t.Fatal(restored)
	}
	if _, err = l.CanvasSummaryOf(ctx, nb.ID); err != nil {
		t.Fatal(err)
	}
}

func TestRejectUnknownCanvasAndDamagedOwnership(t *testing.T) {
	l, _ := openLib(t)
	if _, e := l.Spaces(t.Context(), nil, PersonalSpace, SpaceAction{Action: "moveCanvas", Canvas: "nb:absent"}); !errors.Is(e, ErrStudyInvalid) {
		t.Fatal(e)
	}
	if e := os.Mkdir(l.Abs("spaces"), 0700); e != nil {
		t.Fatal(e)
	}
	path := l.Abs("spaces/ownership.json")
	for _, raw := range []string{"{", `{"states":{"course:foo":"oops"},"owners":{}}`} {
		if e := os.WriteFile(path, []byte(raw), 0600); e != nil {
			t.Fatal(e)
		}
		if _, e := l.Spaces(t.Context(), nil, "", SpaceAction{}); !errors.Is(e, ErrStudyInvalid) {
			t.Fatal(e)
		}
		if b, e := os.ReadFile(path); e != nil || string(b) != raw {
			t.Fatal("damaged record overwritten")
		}
	}
}
