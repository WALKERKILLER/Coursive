# Recover canvas edits before reading the daemon

## Status

Accepted

Class: architecture

## Context and Problem Statement

Requiring a stale-revision response to create a recovery snapshot leaves unsaved edits exposed when the daemon cannot respond. Requiring a successful daemon read before showing the draft also prevents useful recovery during an outage.

## Decision Drivers

The split canvas remains the shared copy. A recovery snapshot belongs to one local board and keeps its original revision and content address. Inline and PDF editors must report success before canvas navigation can rely on this snapshot.

## Considered Options

- Resume only after the daemon can open the board.
- Open the private snapshot and verify the shared base through the existing save pipeline.

## Decision Outcome

The recovery store orders operations by board key across consecutive views. Flutter opens the snapshot immediately and reconciles the shared base before uploading. Equal bases take the normal conditional save path. Identical durable contents with a changed base recognize a lost acknowledgement. Different contents preserve both copies for version selection. A view that has closed cannot clear the next view's checkpoint. Only navigation may accept a durable local checkpoint after a failed shared save.

## Pros and Cons of the Options

Showing a recovered board permits local work during a daemon outage. The comparison is deliberately exact. Some equivalent projections can still require manual review when their serialized forms differ.

## Links

- [Local canvas contract](../specs/0038-local-canvas-files.md)
- [Flutter recovery store](../../app/lib/features/study_canvas/model/study_recovery_draft.dart)
- [Widget regressions](../../app/test/study_canvas_ui_test.dart)
