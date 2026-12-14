# Space ownership

Artifact-Version: 1
Status: Implemented
Review: The requested contract is recorded here for upstream review.

## Intent

Open a writable personal library without account setup. Preserve course directories, notebook identities, conversation logs and sync paths.

## Contract

GET /api/spaces projects a permanent personal space and a course-capable space per course. Each has material roots, timeline materials, canvas IDs and conversation IDs. A timeline material points at its existing lecture assets, transcript, courseware and default canvas. A notebook's primary pack supplies its initial owner. A move changes only ownership, retaining citations and linked packs.

POST /api/spaces/{id} accepts an action (impact, archive, trash, restore, dissolve or moveCanvas with canvasId). Trash and dissolve require confirm after inspecting impact. Restoration reactivates the original identity. Dissolution redirects all four asset indexes to personal storage without renaming originals. Personal storage cannot be removed. Impact identifies linked canvases across pack boundaries. Legacy course context grants remain limited to the original course.

## Plan

Read the catalog and session headers in place. Persist explicit exceptions with one atomic replacement under the library. Use the existing folder API for writes. Never repair a malformed ownership record by dropping it.

## Verification

Exercise fresh and existing libraries, interrupted writes, repeated open, move, lifecycle transitions and scoped plugin access.

## Evidence

[Library tests](../../daemon/internal/library/spaces_test.go) and [plugin tests](../../agent/src/plugins.test.mjs).
