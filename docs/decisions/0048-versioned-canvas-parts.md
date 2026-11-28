# Publish canvas edits as versioned parts

## Status

Proposed

Class: architecture

## Context and Problem Statement

A canvas can contain independently edited cards, connections, Markdown and thousands of strokes. Offline devices can publish two valid changes from the same base. Course-folder transport preserves file versions, while raw directory replication can deliver files out of order.

## Decision Drivers

Keep original media in the library. Preserve source addresses, stroke IDs, drawing order, student edits and recoverable concurrent versions. Publishing a moved card should take space proportional to the edit.

## Considered Options

- Continue synchronizing one JSON document per canvas.
- Overwrite a current file per card and rely on provider-specific conflict filenames.
- Publish immutable changes to named parts, with content-checked dependencies.

## Decision Outcome

Use a format local to each canvas. A change identifies its parents and replaces or deletes particular parts. Markdown bodies have their own files. A reader applies a change after its referenced parts and parents are present. Concurrent edits of distinct parts combine. Concurrent versions of the same part remain addressable by their change IDs. The application can materialize any complete revision as a portable canvas JSON.

## Pros and Cons of the Options

The whole-document format is convenient for export. Stable mutable filenames make ordinary file browsing easy but lose the relationship between two concurrent metadata and text edits. Immutable changes add a history index and consume disk space for edited parts. They provide a publication boundary shared by local storage, WebDAV and folder replication.

## Links

- [Canvas file contract](../specs/0038-local-canvas-files.md)
- [Independent canvas documents](0038-independent-canvas-documents.md)
