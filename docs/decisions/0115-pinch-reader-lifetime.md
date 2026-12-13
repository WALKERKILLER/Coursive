# 0115 — Keep mounted PDF readers through a transient overview

## Status

Accepted
Class: architecture

## Context and Problem Statement

A single pinch can cross both edges of the overview hysteresis. Replacing every mounted paper with a thumbnail disposes the reading state and releases its document lease. Reversing direction then opens the papers together and loses the in-progress reading position.

## Decision Drivers

Preserve scroll position and the existing appearance of overview. Keep the viewport, gesture and document lease owners unchanged. Offstage readers must not claim input or navigation pixels.

## Considered Options

- Rebuild readers whenever the zoom level returns to detail.
- Retain documents for a grace period after eviction.
- Keep existing readers on the mounted stage for the current pinch.

## Decision Outcome

The canvas keeps an already mounted inline reader offstage behind its thumbnail only while pinching. The existing contact notifier invalidates the overview on pinch end, including cancellation. A reader leaving the mounted stage is still evicted. Hidden readers do not participate in manual PDF hit testing. The existing paper lease and save path still own teardown.

## Pros and Cons of the Options

- Immediate eviction minimizes transient memory but discards scroll state during direction changes.
- A timed lease could reduce file opens across gestures but would still discard widget state and introduce an additional eviction policy.
- Keeping the mounted subtree preserves the reading position. It retains native resources and can incur layout work until the gesture ends or the card leaves the mounted stage. Thumbnails entering the stage never open new readers.

## Links

- [Camera input ownership](0111-retained-camera-input.md)
- [Reader lifetime and persistence tests](../../app/test/notebook_canvas_test.dart)
- [Viewport and thumbnail policy](../../app/lib/features/study_canvas/study_viewport_culling.dart)
