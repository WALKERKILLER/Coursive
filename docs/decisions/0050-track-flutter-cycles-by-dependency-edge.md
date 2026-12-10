# Track Flutter import cycles by dependency edge

## Status

Accepted

Class: architecture

## Context and Problem Statement

After removing reverse imports of the app shell and settings pages, 24 hand-written libraries still belonged to one strongly connected component. Flutter compilation permits these imports. Knowing the number of libraries alone does not tell reviewers whether a new change has coupled two existing members more tightly.

## Decision Drivers

Contributors need to identify the exact import or export that closes a loop. Changes that resolve an old dependency must narrow what future changes can reintroduce. Generated localization and feature code both participate in the graph.

## Considered Options

- Reject every cycle immediately.
- Limit the count or size of cyclic components.
- Compare the set of edges inside strongly connected components to a reviewed baseline.

## Decision Outcome

Keep the existing cyclic edges in a versioned debt inventory. CI reports each added or removed edge; delete the resolved entries when a change removes them. Review proposed increases with the reasons the dependency must be cyclic. Generate the graph from Dart directives in an independent tooling package. The application's dependency resolution stays separate.

## Pros and Cons of the Options

An immediate ban would require migrating multiple features together. A count limit could hide a regression behind an unrelated improvement. An edge inventory produces reviewable diffs, at the cost of listing every dependency inside a cycle. Conditional imports contribute all local alternatives, so the graph describes the whole source tree across platforms.

## Links

- [Checker](../../scripts/flutter-architecture/check.dart)
- [Current cyclic dependencies](../../scripts/flutter-architecture/cycles.txt)
- [Architecture work register](../architecture-work.md)
