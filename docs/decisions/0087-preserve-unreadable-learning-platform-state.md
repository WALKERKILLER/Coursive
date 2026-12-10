# Preserve unreadable learning-platform state

## Status

Accepted

Class: architecture

## Context and Problem Statement

The learning-platform snapshot stores cached source data alongside local completion, visibility and course links. Rebuilding the cache from a remote source cannot recover those local choices.

## Decision Drivers

An absent snapshot can start an empty cache. A snapshot with unreadable bytes, an invalid shape or an unsupported version may still contain user data. The source list has an existing error field.

## Considered Options

- Treat an unreadable snapshot as an empty cache and refresh.
- Require a valid snapshot before admitting a refresh or a local write.

## Decision Outcome

The service accepts version 1 snapshots with a source map and valid platform entries. Additional JSON fields are tolerated on read. A failed initial read keeps the file in place and leaves the service eligible to load it again. The status view reports the failure, and refresh stops before contacting the source. After a successful load, the service owns the local cache for the life of the process.

## Pros and Cons of the Options

An automatic refresh can replace cached provider data but would erase local choices. Retaining the file allows recovery at the cost of temporarily withholding cached courses and local changes.

## Links

- [Learning-platform state service](../../daemon/internal/lms/lms.go)
- [Recovery regression](../../daemon/internal/lms/lms_test.go)
