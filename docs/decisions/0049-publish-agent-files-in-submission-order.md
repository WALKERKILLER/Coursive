# Publish assistant state files in submission order

## Status

Accepted

Class: architecture

## Context and Problem Statement

Two task creations can capture successively larger task lists before either save finishes. If both saves use the same staging file, one rename can consume the other writer's file. Unique staging names alone still allow the older snapshot to finish last.

## Decision Drivers

Readers need complete files. A successful save must survive an earlier pending save to the same path. Unrelated files may be written independently. Existing consumers depend on their current file encodings and permissions.

## Considered Options

- Give each state owner a mutex and its own replacement procedure.
- Use a single host-wide queue.
- Order replacements by destination path within the host and stage each file beside its destination.

## Decision Outcome

Use [replaceFile](../../agent/src/atomic-file.mjs) for staged replacement in the Node assistant host. The caller supplies the complete contents and mode. A failed publication rejects its caller and releases its place in the queue. The state owner handles read-modify-write transactions and append ordering when its domain needs them.

## Pros and Cons of the Options

Separate implementations repeat permission, failure cleanup and ordering rules. A global queue couples unrelated writers. Per-path ordering adds a short-lived map entry for each busy path. It covers one host process and provides atomic visibility through rename. Power-loss durability would also require flushing to stable storage.

## Links

- [Scheduled task restart regression](../../agent/src/tasks.test.mjs)
- [Provider settings](../../agent/src/provider-files.mjs) retain the existing Pi files and use the publication primitive for each changed document. The model pipeline orders the whole edit and runtime reload. Ordinary errors during multi-file publication restore the previous bytes where the file still contains the failed edit. An abruptly terminated process can leave a partial multi-file edit.
- [Publication failure and recovery](../../agent/src/atomic-file.test.mjs)
