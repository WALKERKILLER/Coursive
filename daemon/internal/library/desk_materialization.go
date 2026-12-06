package library

import (
	"slices"
	"strings"
	"unicode/utf8"
)

func normalizeDeskOperations(d *DeskDraft, version int) error {
	d.Materialization = version
	d.Operations = slices.Clone(d.Operations)
	for i := range d.Operations {
		op := &d.Operations[i]
		switch op.Op {
		case "add":
			if op.Path != "" || op.LectureID != "" || (op.Format != "" && op.Format != "text" && op.Format != "markdown") {
				return ErrStudyInvalid
			}
			if version == 0 {
				continue
			}
			if op.Format == "" {
				op.Format = "markdown"
			}
			op.Width, op.Height = 360, 180
			if op.Format == "markdown" {
				op.Width, op.Height = 480, 280
				if longDeskHandout(op.Text) {
					op.Width, op.Height = 560, 420
				}
			}
		case "add_material_card", "add_lecture_card":
			if version == 0 || op.Format != "" || len(op.Verified) > 0 || op.Text != "" || (op.Op == "add_material_card" && (op.Path == "" || op.MaterialSHA == "" || op.LectureID != "")) || (op.Op == "add_lecture_card" && (op.LectureID == "" || op.Path != "")) {
				return ErrStudyInvalid
			}
		default:
			if op.Format != "" || op.Path != "" || op.LectureID != "" || len(op.Verified) > 0 {
				return ErrStudyInvalid
			}
		}
	}
	return nil
}

func richDeskDraft(d DeskDraft) bool {
	for _, op := range d.Operations {
		if len(op.Verified) > 0 || op.Op == "add_material_card" || op.Op == "add_lecture_card" {
			return true
		}
	}
	return false
}

// Version one stores the resulting dimensions in every new note operation.
func longDeskHandout(text string) bool {
	if utf8.RuneCountInString(text) > 800 {
		return true
	}
	headers := 0
	var fence string
	for line := range strings.SplitSeq(text, "\n") {
		trim := strings.TrimLeft(line, " ")
		if len(line)-len(trim) > 3 {
			continue
		}
		if fence != "" {
			if strings.HasPrefix(trim, fence) && strings.Trim(strings.TrimSpace(trim), fence[:1]) == "" {
				fence = ""
			}
			continue
		}
		if strings.HasPrefix(trim, "```") || strings.HasPrefix(trim, "~~~") {
			fence = trim[:len(trim)-len(strings.TrimLeft(trim, trim[:1]))]
			continue
		}
		title := strings.TrimLeft(trim, "#")
		count := len(trim) - len(title)
		if count >= 1 && count <= 6 && (strings.HasPrefix(title, " ") || strings.HasPrefix(title, "\t")) {
			headers++
			if headers == 2 {
				return true
			}
		}
	}
	return false
}
