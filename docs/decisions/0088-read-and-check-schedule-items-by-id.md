# Read and check schedule items by ID

## Status

Accepted

Class: architecture

## Context and Problem Statement

A schedule record found by a date-range search can fall outside the default list's first 1,000 rows. Preparing or applying a confirmation through that list could miss a valid record.

## Decision Drivers

The assistant already knows the record ID and can save the original fields on a confirmation. The daemon owns the durable row and the learning-platform cache.

## Considered Options

- Search the paginated or filtered list when preparing and applying an edit.
- Read one record by ID when preparing and compare the saved snapshot in the write.

## Decision Outcome

Preparation uses the authenticated single-record read for both schedule sources. The existing patch checks the captured values in the daemon. Undo expects the values written by the confirmed edit. A stale snapshot surfaces the conflict so the user can choose whether to prepare the action again.

## Pros and Cons of the Options

A list search depends on list filters and capacity and cannot protect a later write. Direct lookup uses one read and leaves the write preconditions in the services that own the data. The host and daemon ship together.

## Links

- [Assistant schedule contract](../specs/0037-assistant-course-workspace.md)
- [Schedule controller](../../daemon/internal/server/plan.go)
- [Saved operation tests](../../agent/src/workspace-writes.test.mjs)
