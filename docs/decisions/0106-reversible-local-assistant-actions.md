# Authorize reversible local assistant actions by target

## Status

Accepted
Class: architecture

## Context and Problem Statement

A learner may be writing on one canvas while a paired assistant assembles a lesson on another. Requiring foreground focus for each read or a modal prompt for each local edit interrupts both activities. A later undo may encounter student work added after an assistant action.

## Decision Drivers

Preserve the owner’s chosen scope, uninterrupted input, verifiable citations, learner history and recovery across restart.

## Considered Options

1. Review every batch in the foreground.
2. Apply local actions within an explicit device grant and persist item-level undo.
3. Restore whole-canvas checkpoints.

## Decision Outcome

Choose option 2. Default to foreground review. For explicit full access, authorize the actual local target, commit reversible work and group receipts by task. Restore only unchanged after-states. A full grant belongs to the device’s paired assistants. A new session with a known receipt can recover a task after restart. The local owner can always use Settings to undo retained work. Both assistants use the native quiz and layered memory stores. Each question cites an original read. Memory carries learning context only.

The daemon protects strokes and student attempts, preserves original files, requires consent for external file processing, and isolates credentials and permission controls. A course-scoped service consent binds the service and credential fingerprint. These rules revise the per-action review requirements in [0102](0102-device-local-external-assistant-trust.md).

## Pros and Cons of the Options

Foreground review gives direct oversight and remains the default. Target-scoped execution removes repeated prompts but needs durable receipts and atomic conflict detection. Whole-document restoration costs less bookkeeping but would discard later handwriting, answers or edits.

## Links

- [External MCP bridge](../specs/0041-external-mcp-canvas-and-material-bridge.md)
- [Canvas and course memory](../specs/0040-canvas-ai-drawer-and-layered-memory.md)
