# Distinguish stylus touchdown holds from endpoint holds

## Status

Superseded by [0040](0040-pen-writing-and-uniform-card-transforms.md)
Class: feature

## Context and Problem Statement
Pen contact could mean writing or moving a card.

## Decision Drivers
Preserve handwriting and deliberate selection.

## Considered Options
Lasso, immediate drag or a timed hold.

## Decision Outcome
A stationary pen could select a card before drawing began. A hold at the end of a stroke controlled shape recognition.

## Pros and Cons of the Options
A lasso required a mode switch even for one card. Immediate dragging intercepted handwriting. A timed hold preserved writing but delayed selection.

## Links
[Predecessor](0026-canvas-card-input-ownership.md) · [Drawing controls](../drawing-controls.md) · [Input research and provenance](../notein-input-reference.md)

[Input tests](../../app/test/study_input_modes_test.dart) · [Shape tests](../../app/test/study_shape_test.dart) · [Video controls](../../app/test/study_video_hold_test.dart)
