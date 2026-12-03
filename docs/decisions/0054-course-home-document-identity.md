# Derive course home canvas identities from the document format

## Status

Accepted

Class: architecture

## Context and Problem Statement

Each course has a deterministic home canvas so two devices can create it while offline. A home from a retired document format can occupy that identity indefinitely. Its course folder still contains usable materials.

## Decision Drivers

Opening a course must lead to an editable canvas. Existing originals and retired handwriting must remain recoverable. Independently created course homes must converge when devices synchronize.

## Considered Options

- Rewrite the occupied home on first open.
- Allocate a random replacement when a device discovers an unsupported home.
- Derive the home identity from the course and the supported document format.

## Decision Outcome

The daemon includes the document format when deriving a course home ID. Devices share one identity for each course in that format. Course materials continue to use the course directory. An unexpected notebook or unreadable board occupying the current identity prevents adoption.

## Pros and Cons of the Options

Rewriting would expose the sole copy of handwritten work to a partial upgrade. Random replacements can diverge during offline creation. A deterministic replacement leaves the archive intact and reuses the materials, at the cost of keeping a separate notebook directory for each retired format.

## Links

- [Canvas document contract](../specs/0036-canonical-canvas.md)
- [Material folder ownership](0051-canvas-material-folders.md)
- [Retired document readers](0052-canonical-canvas-format.md)
