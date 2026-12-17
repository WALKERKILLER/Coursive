# Repeated sync after a slow library refresh

Artifact-Version: 1

## Executive summary

A tablet received a canvas pin change and repeatedly reported an incomplete sync. Rebuilding the course index exceeded the same short deadline on every attempt. Earlier tests covered explicit index failures and fast imports. A slow successful import also needs a test that follows the round through learning-state merge.

## Summary

The working file already contained the new pin. A failed local refresh deferred learning-state merge and publication of the device manifest. The progress display could still show an unfinished local file count while later phases were running.

## Timeline

On 2026-12-13, repeated index deadline errors followed a small transfer. Two isolated libraries reproduced the redundant refresh on a pin change. A simulated ninety-second index reproduced the partial result and skipped merge. Interrupting the refresh before it returned also exposed a missing retry on restart.

## Root cause

The receipt path treated notebook changes like imported lectures. Each changed learning-state merge could trigger another file scan after the database transaction had already committed. An active import used the thirty-second cleanup deadline, and a slow round could consume the next polling interval before it finished. Only a returned failure recorded pending index work. An interrupted callback left identical bytes on disk with no pending refresh.

Only selected cache misses advanced the local file counter. Later phases left that counter on screen. Small fixtures and immediate callback failures missed both the timing interaction and the interruption window.

## Guardrails

- [Folder receipts](../../daemon/internal/datasync/folder_test.go) exercise slow indexing, cancellation, restart and progress on a warm cache.
- [Reader integration](../../daemon/internal/server/folder_integration_test.go) checks pin changes and playback against real files, the index and page events.
- [Automatic polling](../../daemon/internal/datasync/automatic_test.go) exercises consecutive failures with a simulated clock and checks that a completed save does not start a duplicate round.
- [Reindex cancellation](../../daemon/internal/library/reindex_cancel_test.go) holds the index write lock so a deadline lands in the tail phases, where a zero count used to pass for success.
