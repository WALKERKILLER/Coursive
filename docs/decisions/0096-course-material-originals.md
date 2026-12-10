# Keep course folder originals and placed canvas assets independently addressable

## Status

Proposed

Class: architecture

## Context and Problem Statement

A student can rename an original in the operating system or move it to another study folder. A saved canvas may still refer to a particular version of that document.

## Decision Drivers

Preserve existing canvas references, allow native file organization, and prevent later downloads from overwriting the user’s work.

## Considered Options

- Store a path to the mutable folder file in every card.
- Put imported course files directly in the canvas storage directory.
- Keep a user-visible folder tree and publish a snapshot when the student places a file.

## Decision Outcome

Each course owns a visible materials tree. Placement sends the opened original through the existing asset importer. School downloads record which version they published. Subsequent downloads preserve existing targets and can publish distinct versions.

## Pros and Cons of the Options

A path-only card uses less space but loses its source after a rename. Exposing canvas storage to routine file moves makes an ordinary organization task capable of separating a document from its shards. Independent snapshots cost disk space and preserve the card’s source version.

## Links

[Course folder contract](../specs/0039-course-material-folders.md) and [canvas file storage](../specs/0038-local-canvas-files.md).
