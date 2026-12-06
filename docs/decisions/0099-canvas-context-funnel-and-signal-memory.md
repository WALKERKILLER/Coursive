# Bound assistant context per canvas and promote memory on learner actions

## Status

Proposed

Class: architecture

## Context and Problem Statement

A canvas can contain handwritten notes, recording references and links into a course with many large originals. A learner needs to see what the assistant is answering about and choose which answers become part of the canvas. The conversation, canvas document and learner profile have different lifetimes and sync scopes.

## Decision Drivers

- Keep selection, reading position and camera stable while asking or reading an answer.
- Bound the initial model input independently of course size and retain verifiable source locations.
- Keep durable personal data within its existing file owner and respect explicit corrections after concurrent changes.

## Considered Options

1. Attach selected evidence per turn, advertise a bounded canvas map and read sources on demand. Promote durable memory on explicit learner actions.
2. Mount the course corpus in every conversation and periodically consolidate complete chat histories.
3. Keep the conversation inside each source card and give each card its own durable memory store.

## Decision Outcome

Choose the first option. The drawer belongs to the canvas; an individual question owns its focus. The daemon owns map projection, evidence scope and session ownership. The assistant host distills accepted results through the existing protected memory writer. The learner can deliberately place a reply or accept a proposal using the canvas transaction that owns the resulting content.

## Pros and Cons of the Options

Turn-scoped evidence limits unrelated disclosure and makes citations traceable. A follow-up outside the current focus can require another search. Corpus injection makes retrieval simpler but consumes context even for unrelated material. Per-card chats keep local history close to its source but fragment cross-card questions and introduce additional sync ownership.

## Links

- [Drawer, context and memory contracts](../specs/0040-canvas-ai-drawer-and-layered-memory.md)
- [Canvas file and proposal ownership](../specs/0038-local-canvas-files.md)
- [Course and standalone material directories](../specs/0039-course-material-folders.md)
- [Resident assistant memory](../specs/0007-resident-bot-and-course-agents.md)
