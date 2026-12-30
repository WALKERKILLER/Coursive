# Scope ink replay to the renderer that owns it

## Status

Accepted
Class: architecture

## Context and Problem Statement

A canvas viewport repaints consecutive strokes in document order. A reader can paint one annotation at a time while zooming a page or compositing video. Removing per-stroke recordings from the viewport made direct readers reconstruct paths every frame. Strokes also survive removal through undo and can be shared by two documents.

## Decision Drivers

Preserve translucent overlap, pressure samples, paper tone and paint order. Bound native allocations and release them on eviction, removal and document changes.

## Considered Options

- Record every stroke independently for its entire lifetime.
- Keep only the viewport batches and reconstruct paths for individual callers.
- Give each consumer a bounded replay lifetime and share the sample renderer.

## Decision Outcome

The viewport owns batches of up to 64 ordered strokes. Direct calls to `StudyStroke.paint` borrow a per-collection cache of up to 2048 pictures, each covering one immutable stroke of at most 65 samples. A weak handle follows the most recent attachment. Missing or retired owners and longer strokes draw directly. Detachment retires that owner's entry. Tone replacement, eviction, list replacement and document disposal release the corresponding pictures.

Both consumers use `recordInk` to draw the original samples. Creating a batch bypasses the individual cache. Native pictures stay out of save snapshots. A shared stroke can lose a cache hit when another document closes, with identical rendering.

## Pros and Cons of the Options

Lifelong recordings retain native memory with undo history. Rebuilding paths simplifies ownership but increased the mixed-media workload on Android. Separate lifetimes add one weak handle per stroke collection, a reference per stroke and a bounded table for direct drawing. The reader pays a new recording cost after eviction. Replaying a picture at the current scale preserves vector detail.

## Links

- [Sample renderer and save snapshot](../../app/lib/features/study_canvas/model/study_document.dart)
- [Direct replay ownership](../../app/lib/features/study_canvas/model/study_document_index.dart)
- [Viewport replay](../../app/lib/features/study_canvas/ink/study_viewport_culling.dart)
- [Rendering, eviction and release tests](../../app/test/canvas_render_resources_test.dart)
- [Device workload](../../app/benchmark/mixed_media_device.dart)
