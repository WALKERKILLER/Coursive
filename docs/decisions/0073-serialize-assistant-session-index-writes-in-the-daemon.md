# Serialize assistant session index writes in the daemon

## Status

Accepted

Class: architecture

## Context and Problem Statement

Folder sync and the assistant host can replace the same session index. A fresh read in Node can become stale while Go projects a received generation. A second failure occurs when a new export rebuilds the course cache before a failed projection is retried.

## Decision Drivers

Preserve existing session IDs, ownership, backup format and exchange files. Serialize local changes with file replacement and reuse the daemon's cancellation and error handling. Preserve the received cache until its records are visible in the private index.

## Considered Options

- Give Go and Node a shared filesystem lock and retain both implementations.
- Give the daemon the write path and have the assistant request one conversation change.
- Split the index into per-session files and version the backup and exchange formats.

## Decision Outcome

The assistant uses its authenticated local connection to request a change by session ID. The daemon reads and atomically publishes the current index inside the existing operation gate. Sync, backup restore and confirmed conflict recovery use the same gate. The assistant reads the resulting local file for its conversation list.

A pending folder projection runs before any new course cache is generated. If the projection still fails, the round reports incomplete refresh and keeps the cache for its next attempt.

## Pros and Cons of the Options

The daemon already owns transfer admission and backup restoration. Reusing that gate leaves one writer implementation and keeps the current disk format. A user may have to retry a conversation mutation if a long transfer owns the gate. A cross-platform lock would keep two edit implementations and need crash recovery. Per-session files could narrow contention at the cost of a format migration.

## Links

- [Course folder sync contract](../specs/0023-course-folder-sync.md)
- [Daemon session index](../../daemon/internal/datasync/session_metadata.go)
- [Go and Node regression](../../daemon/internal/server/folder_session_metadata_test.go)
