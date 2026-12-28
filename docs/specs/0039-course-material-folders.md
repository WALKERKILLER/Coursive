# Course material folders and preparation

Artifact-Version: 1
Status: Implemented
Approved-By: deployment owner, explicit request for shared course folders and on-demand preparation

## Intent

Students can organize course originals from the materials page or the canvas drawer. Placing an original on a canvas creates a card that remains readable when the original moves.

## Contract

The course’s materials directory holds user files. Independent notebooks without a course own their own tree. Both views use the same authenticated folder endpoints. Users can move entries to vacant relative names. Concurrent uploads to one name preserve the first completed file. School downloads use a source receipt so that moving or annotating the published copy survives a repeated download. A changed download receives a distinct name when necessary.

Explicit placement uses the existing asset importer. Word documents and PowerPoint presentations retain their bytes and reading order. Other attachments use a text card marked `file-original` with the original’s title and path. Removing the card preserves both the placed asset and the folder copy. Canvas persistence follows [0038](0038-local-canvas-files.md).

A folder PDF is parsed on request. The cache under `.coursive/mineru/` is keyed by file contents and parser options. Equivalent requests share preparation and can regenerate a missing result. Recording cards can request a short transcript beginning at the current position. The daemon sends only the requested audio interval to the configured recognizer.

## Plan

The daemon resolves notebook and lecture identities to the existing course or notebook roots. The app uses one folder browser for both entry points. Original publication and snapshot ownership follow [Decision 0096](../decisions/0096-course-material-originals.md).

## Verification

Exercise folder moves, collisions, repeated and updated downloads, conversion after placement and removal of a card. Check concurrent PDF preparation, rebuilding a missing cache, and separate frame and transcript requests for the same clip.

## Evidence

[Download publication](../../daemon/internal/library/course_materials_test.go), [PDF preparation](../../daemon/internal/library/material_parse_test.go), [Office and generic originals](../../daemon/internal/library/study_office_test.go), [clip caching](../../daemon/internal/library/study_clip_cache_test.go) and the [isolated daemon workflow](../../scripts/canvas-folder-e2e.mjs) cover these operations.
