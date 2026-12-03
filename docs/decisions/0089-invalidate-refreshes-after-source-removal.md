# Invalidate refreshes after source removal

## Status

Accepted

Class: architecture

## Context and Problem Statement

A learning-platform refresh keeps a snapshot of the available source providers. Uninstall removes a provider and its cache, but a queued or in-flight refresh could recreate the old cache.

## Decision Drivers

The source registry owns installed providers and the learning-platform service owns its cache. Provider calls can block. A fresh installation can reuse the same source ID.

## Considered Options

- Let removal wait for the provider call or the full refresh batch.
- Invalidate old refresh ownership when the service forgets a source.

## Decision Outcome

The registry removes the provider before the service forgets its cache. A refresh captures the removal sequence before reading the provider list. The service skips sources removed since that capture and checks ownership again before publishing cached data or clearing refresh status. A new installation can begin a refresh independently of an obsolete provider response.

## Pros and Cons of the Options

Waiting for a provider would make uninstall depend on network response time. Invalidation keeps provider calls outside the service lock and prevents stale in-process publication. Disk failure during removal spans the registry and cache and has its own recovery requirements.

## Links

- [Learning-platform refresh](../../daemon/internal/lms/lms.go)
- [Source removal](../../daemon/internal/server/sources.go)
- [Refresh regressions](../../daemon/internal/lms/lms_test.go)
