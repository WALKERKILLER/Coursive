# The daemon owns assistant session index writes

## Status
Accepted

Class: architecture

## Context and Problem Statement
The assistant assigns a scope when creating a conversation. Course synchronization imports scopes for received conversations. Both operations update the same portable JSON object. Replacing a snapshot read by another process can erase an unrelated session.

## Decision Drivers
Keep existing libraries and backups readable, preserve unrelated entries and fields, retain the supported Node.js runtime range, and return an error when scope persistence fails.

## Considered Options
- Send single-session edits to the daemon that owns synchronization.
- Retain two writers and implement a common filesystem lock with crash recovery on all platforms.
- Move the portable index into a new database and migrate both writers.

## Decision Outcome
The supervised assistant sends a classification or deletion for one session. The daemon reads and edits the current file under mutual exclusion. Course imports establish validated ownership before installing session logs. The host learns the result after persistence. The on-disk index remains the input for subsequent reads and exports.

## Pros and Cons of the Options
The daemon already coordinates restores and sync. A host edit can wait for one of those operations. A cross-process lock would require compatible acquisition, cancellation and crash recovery in two runtimes. A database migration would introduce a second backup format for a small index.

## Links
- [Course synchronization and recovery](../specs/0023-course-folder-sync.md)
- [Cross-process verification](../../daemon/internal/server/session_index_test.go)
