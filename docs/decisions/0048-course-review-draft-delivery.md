# Deliver course review suggestions to a canvas draft

## Status
Accepted

Class: feature

## Context and Problem Statement
People can discuss several lectures in one course session and can mount several courses on one notebook. A background learner needs an address for a suggestion and a durable record of the student's decision. The same turn can arrive through synchronization or be retried after a lost response.

## Decision Drivers
Keep consent revocable, limit disclosure to the relevant course and preserve each accepted or rejected decision. A student's question is a source for a review prompt. It supplies no evidence of proficiency.

## Considered Options
- Feed course sessions into global memory consolidation.
- Write a proposed review card directly into the most recently used canvas.
- Bind the original user turn to one course canvas and submit a pending text card.

## Decision Outcome
Use pending text cards. The host records the chosen target before delivery, under the automatic memory and course learning switches. The daemon verifies the persisted settings, session ownership and canvas ownership. The existing draft sidecar records the decision. A deterministic ID derived from the original turn allows several devices to submit the same suggestion to that canvas.

## Pros and Cons of the Options
Global consolidation can combine information across courses. Direct placement saves a click but interferes with active work and makes retries difficult to distinguish from new cards. Pending proposals preserve the student's review and undo workflow. A course with several possible targets needs an explicit canvas or lecture, and the host must retain small delivery receipts.

## Links
- [Course tutor memory](0042-course-tutor-memory.md)
- [Unattended daemon access](0047-scope-unattended-daemon-access.md)
- [Course learning contract](../specs/0035-lesson-study.md)
