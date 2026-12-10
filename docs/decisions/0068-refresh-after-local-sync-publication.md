# Refresh after local sync publication

## Status

Accepted

Class: architecture

## Context and Problem Statement

Backup restore and synchronization can install local files before reporting an error. WebDAV can also merge an assistant log locally while its corresponding remote upload is incomplete. Data readers need to observe the installed files in either case.

## Decision Drivers

Preserve transport errors and retry points. Refresh only the affected local scope. Complete refresh before releasing the sync operation.

## Considered Options

- Refresh after a successful network or backup operation.
- Refresh once after recording the operation's installed local changes.
- Refresh after every file replacement.

## Decision Outcome

File arrival uses a synchronous callback with its own bounded context so a canceled transfer can still refresh installed files. WebDAV tracks local publication separately from its network outcomes. Restore reports the original write error and retains the preview when a later file fails. It still refreshes the parts that were installed. A change in local root identity prevents refresh against a different library.

## Pros and Cons of the Options

Refreshing only after transfer success leaves consumers on stale state after partial publication. Refreshing per file can read an incomplete batch and repeatedly reload the same data. A single refresh for a completed group handles exposure without changing the surrounding transport errors.

## Links

- [Sync receipt handling](../../daemon/internal/datasync/sync.go)
- [Backup restoration](../../daemon/internal/datasync/archive.go)
- [Partial restore regression](../../daemon/internal/server/folder_integration_test.go)
- [WebDAV merge regression](../../daemon/internal/datasync/datasync_test.go)
