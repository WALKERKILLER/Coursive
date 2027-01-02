# Reuse verified versions for local folder synchronization

## Status

Superseded by [0135](0135-folder-idle-receipts.md)

Class: architecture

## Context and Problem Statement
Files can change between sync rounds without a save event.

## Decision Drivers
Detect external edits and object damage.

## Considered Options
Rehash, poll manifests or cache verified versions.

## Decision Outcome
The [discovery contract](../specs/0023-course-folder-sync.md#local-directory-discovery) retains these safeguards.

Persist a disposable, checksummed cache scoped to the target, library format and directory identities. Reuse a digest only for a matching file identity, size, modification time and change time. Require a full read on a miss or an unreliable version. Graph validation receipts cover structural inputs and retain the material constraints checked on each projection. Changes to validation semantics require a cache version bump.

A digest can identify a file without making its path immutable. Stage and verify bytes before publishing, parsing an uncopied index or making a conflict backup. Keep the destination content check and the final installation guard independent of the cache.

## Pros and Cons of the Options
Rehashing read the entire library on every poll. Manifest polling missed external edits and damage to individual objects. Cached digests saved reads only when file versions were reliable.

## Links
- [Full-library exchange](../specs/0023-course-folder-sync.md)
- [Verification and repair tests](../../daemon/internal/datasync/folder_cache_test.go)
- [Idle and incremental benchmarks](../../daemon/internal/datasync/folder_performance_test.go)
