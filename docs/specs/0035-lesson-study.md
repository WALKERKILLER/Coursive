# Lesson study and shared learning context

Artifact-Version: 1
Status: Approved

## Intent

A student opens a lecture's editable handout, asks about a passage, and resumes their outstanding exercise on another personal device.

## Contract

The host resolves course ownership from the lecture in the daemon. The selection runner receives pinned preferences and, in course scope, that course's short memory. Memory text is learning context and never a source for classroom citations. A course preference stays local until the student explicitly requests a global preference. Full memory tools remain with the resident assistant. Course sessions may remember the current student's explicit scoped request. Corrections and deletion take precedence over historic attempts. The existing automatic consolidation switches govern background learning.

Course-session background review requires both automatic memory and course learning to be enabled. The supervised host extracts a bounded plain-text learning question or stated preference from a completed user turn. It binds that Pi session and turn to its explicit canvas or to an unambiguous course canvas. The daemon checks the course association, the persisted switches and the course session index before staging one text card. A stable draft identity preserves an accepted or rejected decision across retries. The receipt contains only the canvas ID, draft ID and decision status. A user accepts the proposal through the normal canvas draft review. Ambiguous courses, shared notebooks and revoked permissions yield no suggestion.

The installed course tutor supplies a versioned lesson handler. The host checks its enabled state and its library-read and workspace grants. Only a direct lesson request can create a Markdown note for that lecture. A second open resumes. Regeneration creates a separate revision for comparison with student edits. Excerpts are drawn from that lecture; teacher emphasis requires an exact verified quotation. The model receives bounded excerpts and any coverage gaps. A handout includes section identifiers, a concrete example, a question and links derived from verified excerpts. The student's explicit submission is the only input to assessment. A selected passage or a hint never submits an answer.

The plugin owns immutable checkpoints. A portable course exchange carries the selected course's teaching journal and its course memory. Private global preferences use personal assistant backup/sync. Concurrent answers to one checkpoint remain available as branches. The canvas displays historical lesson handouts in its shared Markdown reader with passage selection and editing. Opening a canvas with a lesson card reads its linked note without invoking the lesson handler. If a sync has delivered only the canvas, the embedded handout remains readable. Edits to a linked handout require the current external note and its matching base body.

For supported plugins the host provides a short lecture overview and bounded topic lookups. Each lookup covers only the current lecture's transcript, named courseware and slide images. Courseware search results locate excerpts. The host reads the associated text again before offering it as evidence. Only delivered excerpts can become citations. Slide times suggest images to inspect and do not certify transcript alignment. Exam papers attached to the lecture may inform practice after inspection. Materials whose role is unclear are treated as courseware.

The tutor first chooses teaching questions, then reads the material that can answer them. An explanation paragraph may cite more than one excerpt. Classroom examples, supplemental examples and self-tests carry their respective labels. Source links use the original asset identity and location. A saved handout and its outstanding exercise open without new model calls. The optional lookup service preserves access for plugins with the original contract.

## Plan

Use the existing pi model pipeline, note library, grounded selection runner and course-tutor workspace. See [the ownership decision](../decisions/0043-lesson-study.md).

## Verification

Exercise scope isolation, source validation, repeat opening and submission, stale note edits, and restoration from a second working library.

## Evidence

[Agent tests](../../agent/src/lesson-study.test.mjs) cover source lookup, grants and memory isolation. The [lesson widget test](../../app/test/study_lesson_test.dart) covers opening and editing a legacy lesson note, preserving its anchored ink, and reading its embedded copy if the external note is missing. The [folder exchange test](../../daemon/internal/datasync/folder_lesson_test.go) checks selected-course progress and memory.
