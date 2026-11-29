# Compose study reference routes at the app root

## Status

Accepted

Class: architecture

## Context and Problem Statement

Notes, practice, plugins, schedules and the canvas all follow study references. Resolving a document link can construct a player, note, independent canvas or source preview. The note reader owned this dispatch and callers imported the note feature even for a timestamp. Returning to the current player depends on the active navigator and player handle.

## Decision Drivers

Maintain one dispatch for cross-feature study links. Preserve in-place seeking and anchored previews in their current surfaces. Keep the destination widgets out of the callers' import graph and resolve navigation with the live caller context.

## Considered Options

- Keep the dispatch beside the note reader and import it from each surface.
- Pass destination callbacks through each feature's widget tree.
- Bind a typed reference opener above the root navigator.

## Decision Outcome

Bind the app's reference dispatcher using `OpenReference`. Resolve it at activation so each link supplies its current route context and can reuse the existing player. Notes and the canvas retain their in-place handlers and supply them for the matching reference paths.

## Pros and Cons of the Options

Imports from the note reader give direct access to the dispatcher but couple unrelated features. Per-feature callbacks make the dependency explicit at each constructor and require forwarding through intermediate widgets. App-scoped dispatch keeps feature constructors focused and requires a binding in standalone tests that activate a cross-feature link.

## Links

- [Reference entry point](../../app/lib/core/reference_navigation.dart)
- [Route composition](../../app/lib/reference_routes.dart)
- [Flutter dependency gate](0050-track-flutter-cycles-by-dependency-edge.md)
