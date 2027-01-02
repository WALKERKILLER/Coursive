# Hold to select canvas materials

## Status

Superseded by [0026](0026-canvas-card-input-ownership.md)
Class: feature

## Context and Problem Statement
Card titles were hard to target at low zoom.

## Decision Drivers
Precise selection and immediate panning.

## Considered Options
Title drag, body drag or stationary hold.

## Decision Outcome
A hold selected a material before movement.

## Pros and Cons of the Options
Titles were hard to grab at low zoom. Dragging the body moved the card when users tried to pan across a PDF. A hold preserved immediate panning but delayed card movement.

## Links
[Current gestures](../specs/0034-canvas-gesture-and-uniform-scale.md) · [Drawing controls](../drawing-controls.md) · [Input tests](../../app/test/study_input_modes_test.dart)
