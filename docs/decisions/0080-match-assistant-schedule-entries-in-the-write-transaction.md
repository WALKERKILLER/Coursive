# Match assistant schedule entries in the write transaction

## Status

Accepted

Class: architecture

## Context and Problem Statement

The schedule route matched assistant additions against a capped list before writing. Concurrent requests could both pass the comparison. An omitted course ID searched every course and could match a course event for a personal request.

## Decision Drivers

Use the same view ordering for duplicate responses and keep file and index changes atomic. Preserve ordinary user-created entries and course boundaries.

## Considered Options

- Lock both operations in the HTTP handler.
- Check and write in the schedule mirror transaction.

## Decision Outcome

The store checks agent-origin creates against the uncapped day and checks exact course identity. Empty course identity denotes a personal entry for this check. The existing normalized-title comparison stays in force for the same day and course. Cached external assignments may match when the course is known. A duplicate returns the existing item without publishing a snapshot or change event. Manual entry creation stays independent. The library mutex also covers the lookup, insertion and publication within the daemon.

## Pros and Cons of the Options

Checking in the store gives every schedule creation caller the same rules and continues to use the existing SQLite and file mirror transaction. The initial comparison works with the readonly assignment snapshot passed by the route. Matching does not supply an operation receipt across devices or after deletion.

## Links

- [Schedule transaction](../../daemon/internal/store/plan.go)
- [HTTP regressions](../../daemon/internal/server/schedule_persistence_test.go)
- [Imported assignment priority regression](../../daemon/internal/library/schedule_test.go)
