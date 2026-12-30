# Checkpoint local edits while a canvas conflicts

## Status

Accepted

Class: architecture

## Context and Problem Statement

A stale save stores a local recovery draft and pauses writes to the shared canvas. Edits made after that stale write could stay only in memory. Closing the app could restore an older draft without those edits.

## Decision Drivers

The shared canvas keeps its existing revision check. The local snapshot should recover completed edits while a conflict is waiting for a choice. An unavailable remote document should preserve the local version.

## Considered Options

- Stop editing the board while it waits for a version choice.
- Keep checkpointing completed edits to the existing local recovery slot.

## Decision Outcome

The recovery store orders writes and deletion for one open board. It coalesces requests for the same document edit. The view checkpoints a conflicting board when it becomes idle or moves to the background. Choosing the remote version holds saves until it can install a decoded remote response and clear the local slot. Choosing the local version clears the slot after the shared save succeeds.

## Pros and Cons of the Options

Blocking editing avoids late edits but interrupts work during a conflict. Checkpointing preserves the current interaction and carries the cost of serializing an updated local snapshot on an idle or lifecycle boundary.

## Links

- [Local canvas contract](../specs/0038-local-canvas-files.md)
- [Flutter recovery store](../../app/lib/features/study_canvas/model/study_recovery_draft.dart)
- [Canvas widget regression](../../app/test/study_canvas_ui_test.dart)
