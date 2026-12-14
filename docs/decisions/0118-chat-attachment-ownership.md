# Separate chat attachments from published materials

## Status
Proposed
Class: architecture

## Context and Problem Statement

Pasted documents need durable references across devices and should remain private to a chat until a learner publishes them.

## Decision Drivers

Keep logs portable, prevent accidental imports and retain published work after a chat is removed.

## Considered Options

- Put every paste in the materials browser.
- Address private blobs by digest and publish independent assets on demand.

## Decision Outcome

Choose content addressing. Canvas uploads stay under their canvas. Library references bind a root and digest. Model requests hydrate the selected files in memory. Garbage collection runs only after a successful exchange.

## Pros and Cons of the Options

- Immediate import simplifies cleanup but clutters the collection.
- Private staging needs reference scans and a waiting period. Disconnected devices retain orphans longer.

## Links

[Attachment lifecycle](../specs/0046-chat-attachments.md)
