# Canvas owns card-surface navigation

## Status

Superseded by [0027](0027-stylus-card-holds.md)
Class: feature

## Context and Problem Statement
Embedded players competed with canvas gestures.

## Decision Drivers
One camera across card boundaries.

## Considered Options
Widget gestures, direct card drags or canvas routing.

## Decision Outcome
The canvas routes navigation across materials. Playback controls keep separate hit regions. See the [gesture contract](../specs/0034-canvas-gesture-and-uniform-scale.md) for holds and pen input.

## Pros and Cons of the Options
Individual widgets could not reliably coordinate a pinch across cards. Direct drags risked moving cards while browsing or writing. Canvas routing required explicit boundaries around controls.

## Links
[Predecessor](0025-material-hold-selection.md) · [Drawing controls](../drawing-controls.md) · [Input tests](../../app/test/study_input_modes_test.dart) · [Video tests](../../app/test/study_video_hold_test.dart)
