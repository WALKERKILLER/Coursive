# WebDAV sync keeps a shared manifest and a per-device base

## Status
Superseded by [0104](0104-full-library-sync.md)
Class: feature

## Context and Problem Statement
WebDAV clients needed to distinguish offline edits from deletions.

## Decision Drivers
Low idle traffic and reliable conflict detection.

## Considered Options
Directory scans, archives, database sync or a shared manifest.

## Decision Outcome
Each device compared a shared manifest with its last agreed base.

## Pros and Cons of the Options
- Large `PROPFIND` scans hit rate limits and could not distinguish deletions from files never uploaded.
- Archives required full re-uploads and cross-device merges. File sync could not merge SQLite databases or safely copy one without its WAL.
- One manifest read revealed changes, but writers contended for one file.

## Links
- [Spec 0014](../specs/0014-data-sync-and-backup.md)
- [RFC 4918: HTTP Extensions for WebDAV](https://www.rfc-editor.org/rfc/rfc4918)
- [RFC 9110 §13.1.1: If-Match](https://www.rfc-editor.org/rfc/rfc9110#name-if-match)
- [golang.org/x/net/webdav (test server)](https://pkg.go.dev/golang.org/x/net/webdav)
