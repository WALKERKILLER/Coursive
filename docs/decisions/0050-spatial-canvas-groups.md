# Derive frame membership from canvas geometry

## Status

Accepted

Class: architecture

## Context and Problem Statement

A learner can draw a frame around existing materials, move the framed contents together and follow their connections. Earlier clients already round-trip text cards, their generation, world-space strokes and connections.

## Decision Drivers

Preserve old canvases and human handwriting, honor layer locks, and allow a learner to take one card out of a group.

## Considered Options

- Introduce a group object with a persisted list of member IDs.
- Store membership edges alongside the learner's visible connections.
- Store a frame as a text card and derive its contents in frame coordinates.

## Decision Outcome

Use a text card with generation `group-frame`. A frame groups cards on its layer when all four corners fit inside its rotated bounds. Free strokes on that layer must fit with their pen width. A gesture snapshots the members at pointer-down. The existing transform transaction moves member cards and their anchored ink together and enforces their locks. Discarding the frame preserves the contents. Overlapping frames may both show a card, and a joint transform moves it once.

## Pros and Cons of the Options

Spatial membership follows edits made on an older client. Moving a card across a boundary changes its membership. Persisted IDs would require conflict resolution when a member moves or disappears. Membership edges would also share identity and editing controls with visible relationships.

## Links

[Canonical canvas documents](../specs/0036-canonical-canvas.md) supersedes the text-card encoding. Frame membership still follows geometry.

- [Frame geometry](../../app/lib/features/study_canvas/study_group_geometry.dart)
- [Group transform and reader regressions](../../app/test/study_group_frame_test.dart)
