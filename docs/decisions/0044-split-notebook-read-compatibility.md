# Read content-addressed notebook history at the document boundary

## Status
Superseded by [0052](0052-canonical-canvas-format.md)

Class: architecture

## Context and Problem Statement
A notebook can contain catalog metadata and a content-addressed change history without a materialized vector document. Listing, indexing and opening the notebook need the same interpretation of its contents. Other notebooks have a current vector document alongside incomplete historical blobs.

## Decision Drivers
Reading a notebook must preserve its files. An ambiguous or incomplete history must remain recoverable. Clients need a revision and a content identity for their next save.

## Considered Options
- Replay history at the document boundary when the regular file is absent.
- Eagerly materialize all notebooks during discovery.
- Maintain two independent writable document formats.

## Decision Outcome
The regular document is authoritative when present. For a missing document, resolve the single history head, verify content hashes and reconstruct the board and ordered records. A current value can be inherited across branches. Concurrent assignments with incompatible values require an explicit resolution. Use the head hash for compare-and-swap. Only an explicit save publishes the regular file and all existing history remains in place. A catalog-only notebook with no parts directory opens as a blank notebook.

## Pros and Cons of the Options
On-demand replay preserves read-only discovery and has a bounded cost until the first save. Eager conversion would write to libraries on startup and could persist partial data. Dual writers would require a new cross-device conflict protocol.

## Links
- [Independent canvas documents](0038-independent-canvas-documents.md)
- [Isolation of archived notebooks](../../daemon/internal/library/canvas_unified_test.go)
