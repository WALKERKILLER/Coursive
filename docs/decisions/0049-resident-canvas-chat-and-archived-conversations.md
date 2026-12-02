# Keep global canvas questions in the resident session and preserve conversation sidecars

## Status

Accepted

Class: feature

## Context and Problem Statement

Earlier builds opened a canvas-specific chat panel alongside the resident assistant. Each stored its own turns and drafts. The canvas panel also owned evidence navigation, outline recovery and screenshot attachments. Removing its UI required deciding where students could retrieve those records.

## Decision Drivers

Preserve the canvas viewport, the identity of cited evidence and the student's choice of when a conversation becomes a visible card.

## Considered Options

- Import canvas transcripts into the resident session.
- Place a movable aside on the canvas for every old conversation.
- Read original sidecars on request and let the student resume individual conversations as movable asides.

## Decision Outcome

Use the third option. The shelf opens a full-width, read-only history view. Resuming places or reveals one movable aside with the same conversation ID. A draft, a stopped turn and an immutable image therefore remain with their original conversation. New global questions use the resident session from the top-right capsule. The canvas opens with that capsule collapsed. A selection or passage can start a local aside. An explicit pin still places an editable answer card.

## Pros and Cons of the Options

Opening an old canvas reads conversation bodies on demand. Viewing a historical answer leaves its sidecar revision and canvas geometry intact. Following a verified citation temporarily reveals its source. Returning restores the history, its scroll position and the canvas viewport. Importing into a global session would change the source scope of old turns. Automatic placement would add objects before the student chose where to work.

## Links

- [Previous sidebar and pin decision](0024-sidebar-conversations-and-manual-pins.md)
- [Canvas conversation contract](../specs/0021-modular-canvas-conversations.md)
- [Archive regression tests](../../app/test/study_modules_test.dart)
