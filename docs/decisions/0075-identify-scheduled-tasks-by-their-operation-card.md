# Identify scheduled tasks by their operation card

## Status

Accepted

Class: architecture

## Context and Problem Statement

A task can be saved while publishing its operation card result fails. Retrying that card used to generate another task ID. A retry also needs to distinguish a task never created from one the user has since deleted.

## Decision Drivers

Keep the approval and undo routes. Preserve task edits and the task file format. Make retries safe across a host restart. Keep identifiers supplied by the host outside user and model input.

## Considered Options

- Find tasks with matching names, prompts and schedules.
- Journal every operation card and domain write through a new shared transaction protocol.
- Derive one task ID from each operation card and retain compact deletion markers in the task index.

## Decision Outcome

Task cards are saved before automatic or confirmed creation. Automatic creation checks the current approval mode and verifies that storage still holds the proposed operation. The scheduler uses the stored card ID to find or create its task. A card with an existing recorded task ID uses that ID. A retry reuses an existing task as stored and never enqueues a run. The scheduler publishes deletion markers with the task snapshot so retry cannot bring back a removed task.

Task card states become visible after successful publication. An interrupted apply can be reconciled from the same card. An interrupted undo can finish after the task is already gone. A pending card with an existing task cannot be ignored until its result is reconciled. A card whose task was deleted can be ignored.

## Pros and Cons of the Options

Content matching can adopt an unrelated task and lose its undo boundary. A shared transaction across all operations would require contracts for each external side effect. The chosen design gives task creation a durable identity with no new files. The markers stay in the task index so a stale card cannot create the task again. Earlier interrupted cards with no stored task ID have no reliable association to recover.

## Links

- [Task creation and approval constraints](../specs/0016-agent-acts.md)
- [Task snapshot publication](0074-compare-task-snapshot-versions-before-publication.md)
- [Task proposal regressions](../../agent/src/operate.test.mjs)
