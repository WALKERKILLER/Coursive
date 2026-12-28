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
- Retain live card widgets within a bounded working set and move them together with the camera.

## Decision Outcome

The proposal revises card residency in [0143](0143-retained-canvas-projections.md). A lesson-sized canvas mounts all visible-layer cards when the workspace opens. Large documents use the spatial index and a buffered viewport, with explicit retention for active content. Each mounted card has one real header and body under a repaint boundary. The camera transforms the world. A change in camera scale alone never replaces a resident reader with an image.

Markdown readers can defer offscreen layout when selection and passage anchors do not require all glyphs. Widget cards retain their covers and start live content on demand. Ink and connection invalidation, page transforms and gesture ownership remain independent of card residency.

## Pros and Cons of the Options

A texture pool reduces repeated drawing of distant text but adds capture work, memory accounting and a second path for controls. Mounting every reader simplifies input but makes opening a large board depend on all its content. Retaining the live working set pays the opening cost for a whole lesson and can still incur layout when a large board crosses its buffer. It preserves the same input targets and avoids maintaining duplicate card representations.

## Links

[Gesture contract](../specs/0034-canvas-gesture-and-uniform-scale.md), [viewport policy](../../app/lib/features/study_canvas/study_viewport_culling.dart), [reader retention](../../app/test/canvas_interaction_budget_test.dart), [first header tap](../../app/test/canvas_projection_action_test.dart) and [passage navigation](../../app/test/canvas_markdown_window_test.dart).
