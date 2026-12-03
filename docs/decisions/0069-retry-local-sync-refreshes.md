# Retry local sync refreshes

## Status

Accepted

Class: architecture

## Context and Problem Statement

A transport can finish installing files while the library index or assistant metadata refresh fails. Those files remain installed. A later sync may see identical bytes and have no arrival to trigger the missing refresh.

## Decision Drivers

Retry the affected readers across restarts. Keep transport results and local refresh status visible. Avoid restarting readers whose work already succeeded.

## Considered Options

- Reindex and restart readers on every sync.
- Track failed library and assistant refreshes in private sync state.
- Add a background refresh worker with its own queue.

## Decision Outcome

The service refreshes newly affected and previously failed scopes together. Its private configuration records a pending library refresh for the active library path and tracks assistant refresh separately. An unchanged round retries pending work. A successful operation clears its scope. A folder round with a failed library refresh defers the course state merge until the lecture index can validate ownership.

The server publishes page reloads after successful indexing and restarts the assistant after a successful metadata merge. Sync status uses its existing partial and error fields to signal pending local work. Transport errors retain their own result.

## Pros and Cons of the Options

Refreshing on every round would repeatedly scan unchanged libraries and interrupt running conversations. Persisting failed scopes reuses the sync operation and avoids a separate queue. Recovery after process restart depends on the device being able to save its private sync state when the failure is detected.

## Links

- [Sync service](../../daemon/internal/datasync/service.go)
- [Server refresh callback](../../daemon/internal/server/datasync.go)
- [Folder recovery regression](../../daemon/internal/server/folder_integration_test.go)
