# Yield sync indexing to confirmed writes

## Status

Proposed

Class: architecture

## Context and Problem Statement

The operation gate protects installation, reader refresh and publication of a device manifest. Indexing a large library can take longer than a confirmed write or backup restore can wait for the gate.

## Decision Drivers

Preserve bounded waits, prevent concurrent replacement of files being indexed and keep incomplete receipts recoverable across restart.

## Considered Options

- Increase the wait for every confirmed operation.
- Unlock the gate during indexing and reacquire it for publication.
- Interrupt a retryable sync index when a confirmed operation queues.

## Decision Outcome

Choose cooperative interruption. The sync owner records pending readers and keeps the gate until the callback returns. A confirmed operation signals cancellation of the active sync index. If the operation queued during file installation, the sync defers indexing. An interrupted index leaves the receipt partial and prevents publication. A subsequent round rebuilds from installed files before accessing the exchange.

## Pros and Cons of the Options

Longer waits tie interactive requests to library size. Unlocking mid-round would allow a restore or connection change to invalidate the snapshot being published. Cooperative interruption preserves serialization at the cost of repeating work. A slow filesystem call can still outlast a waiting request. Only exhausted index budgets count toward pausing automatic retries.

## Links

- [Refresh after local publication](0068-refresh-after-local-sync-publication.md)
- [Retry pending readers](0069-retry-local-sync-refreshes.md)
- [Data sync and backup](../specs/0014-data-sync-and-backup.md)
- [Contention and recovery tests](../../daemon/internal/datasync/refresh_test.go)
