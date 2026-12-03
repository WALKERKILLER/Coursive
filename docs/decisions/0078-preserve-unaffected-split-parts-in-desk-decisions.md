# Preserve unaffected split canvas parts during draft decisions

## Status

Accepted

Class: architecture

## Context and Problem Statement

A draft decision entered the split writer as a complete typed canvas. It reused existing ink but re-encoded cards, edges, plug-in records and board metadata. Even declining a proposal could remove fields the daemon did not recognize.

## Decision Drivers

Keep review decisions atomic, preserve fields from other installations and retain one full-document contract for canvas editors.

## Considered Options

- Preserve raw fields in every domain and transport structure.
- Reuse the verified split parts outside the draft decision's write scope.

## Decision Outcome

Library validation and the existing revision token still govern draft decisions. The split writer retains unchanged records and order indexes by hash. Moving an existing card patches its two coordinates in the raw record and keeps the Markdown digest and original source anchors. New records use the ordinary encoder. The writer updates the current receipt and board version and revision in the same commit. An undo uses the same path as acceptance and discard.

The proposal scope remains add or move cards and add connections. The library still determines whether a card or edge can be removed on undo. Ordinary editing retains its typed document contract.

## Pros and Cons of the Options

A raw-field map in every domain object makes a local transaction depend on every representation retaining data. Patching verified parts limits the write scope and preserves existing card and ink bytes. Adding a draft operation which edits other fields requires deliberately expanding that scope.

## Links

- [Draft decision persistence](../../daemon/internal/canvasfiles/desk.go)
- [Split schema regressions](../../daemon/internal/canvasfiles/schema_test.go)
