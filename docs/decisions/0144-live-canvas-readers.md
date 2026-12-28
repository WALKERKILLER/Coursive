# Keep live canvas readers across camera movement

## Status

Proposed
Class: architecture

## Context and Problem Statement

A student moves from a chapter to a diagram, scrolls a page and writes on it. A captured card face has no interactive controls of its own. Replacing that face on the first touch can lose a tap or a scroll delta. Capturing, resizing and evicting images during a pinch can also compete with the gesture for time.

## Decision Drivers

Keep the same text, controls, scroll position and accessibility tree through a camera gesture. Bound the work of opening a large document. Preserve paper coordinates and the ordering of ink, cards and links.

## Considered Options

- Cache rendered images of distant cards and restore their controls as needed.
- Keep all readers mounted regardless of document size.
- Retain a working set of live readers and let their paint layer reuse idle captures.

## Decision Outcome

This proposal refines the working set in [0143](0143-retained-canvas-projections.md). A lesson with fewer than 32 cards keeps each visible-layer reader mounted. Larger documents use a buffered spatial query with explicit retention for active content. The camera transforms the world. Each card keeps its own controls, layout, focus, semantics and scroll position.

On Android, iOS and macOS, an idle queue captures at most one eligible face per frame. The canvas gives visible readers priority within a 96 MiB image budget. The paint layer can use that image during camera motion and in overview. Editing, resizing, scrolling or changing ink invalidates the affected face. A missing or stale image falls back to the live reader. After 120 ms of camera rest, visible readers at reading scale resume vector painting. Input stays with the mounted controls throughout.

Markdown readers can defer offscreen layout when selection and passage anchors allow it. Widget cards start live content on demand. Ink and connection invalidation, page transforms and gesture ownership remain independent of card residency.

## Pros and Cons of the Options

Replacing readers with images would require a second path for the first tap and accessibility. Keeping every reader mounted makes opening a large board depend on its entire contents. A bounded working set limits that cost, although crossing its margin still requires layout. Reusing a rendered face trades memory and idle capture work for less raster work during motion. The first gesture on a cold board may still need live painting.

## Links

[Gesture contract](../specs/0034-canvas-gesture-and-uniform-scale.md), [viewport policy](../../app/lib/features/study_canvas/study_viewport_culling.dart), [reader retention](../../app/test/canvas_interaction_budget_test.dart), [first header tap](../../app/test/canvas_projection_action_test.dart) and [passage navigation](../../app/test/canvas_markdown_window_test.dart).
