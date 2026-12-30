# Count canvas libraries across all layers

## Status

Proposed

Class: architecture

## Context and Problem Statement

The canvas root composes the layers. A helper can move from the root into a layer without reducing the number of libraries a reader must follow to understand one operation.

## Decision Drivers

- Keep related code together within its owning layer.
- Make new dependency boundaries visible in review.
- Allow a component to move between directories without changing the count.

## Considered Options

1. Limit files at the root.
2. Limit files across the whole canvas and check each library's dependencies.

## Decision Outcome

Choose option 2. Count each Dart file as one standalone library. The [architecture check](../../scripts/flutter-architecture/check.dart) owns the ceiling and the allowed folder order. Adding a layer or raising the ceiling calls for an explicit change there.

## Pros and Cons of the Options

- A root limit keeps the entry points easy to find. It leaves fragmentation inside a layer unchecked.
- A total limit covers the whole operation wherever its owner lives. It can discourage useful splits, so review the ceiling when a separate responsibility warrants a new library.

## Links

- [Module map](../architecture.md)
