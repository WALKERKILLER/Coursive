# Store handwriting presentation separately from pen samples

## Status

Superseded by [0142](0142-native-ink-cleanup.md)
Class: architecture

## Context and Problem Statement
Recognized text and pen samples have separate editing lifetimes.

## Decision Drivers
Reversible edits and source fidelity.

## Considered Options
Cards, per-stroke copies or a shared presentation.

## Decision Outcome
Each presentation referred to a disjoint set of stroke IDs.

## Pros and Cons of the Options
Replacing strokes with cards lost pen pressure and paper attachment. Per-stroke copies duplicated text and could diverge. A shared presentation required checking stroke references on deletion and transfer.

## Links
[Reversible handwriting review](../specs/0055-ink-beautification.md) and [document coordinate spaces](0140-document-coordinate-spaces.md).
