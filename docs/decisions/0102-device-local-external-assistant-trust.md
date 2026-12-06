# Keep external assistant trust on the device

## Status

Proposed

Class: architecture

## Context and Problem Statement

Some learners use a paired study assistant across several canvases in one sitting. Per-view approval interrupts that workflow. A persistent grant that follows the learner across devices would give a different installation access they did not authorize there.

## Decision Drivers

- Keep the default foreground review behavior.
- Let the learner inspect and revoke persistent authority on the device that grants it.
- Keep costly operations, uploads and publication of draft edits under separate consent.

## Considered Options

1. Keep every exception within the existing foreground session.
2. Store an explicit device policy and continue issuing view-bound grants.
3. Synchronize persistent assistant trust with the course library.

## Decision Outcome

Use a private, device-local policy. A trusted client still exchanges the current foreground descriptor for a scoped grant. An owner can remember an exact canvas, optionally select one linked course, or trust authenticated clients to follow any foreground canvas. Changing the policy invalidates outstanding grants. Both revocation controls persist the default policy before invalidating grants. An HMAC under the installation’s seal key authenticates policy changes. This protects the policy file while the key remains private. A process that can read that key can also sign policies. The private write journal appends operation summaries, survives restart and expires entries after 30 days with a 2,048-entry ceiling. Read polling consumes no journal space.

## Pros and Cons of the Options

Session-only approval is easy to explain but repeatedly interrupts a learner moving between related notes. Device-local policy makes that choice durable and requires explicit revocation and focus handling. A synchronized choice would be convenient but could enable an assistant on a second device without that device’s owner opting in.

## Links

- [External bridge contract](../specs/0041-external-mcp-canvas-and-material-bridge.md)
- [Local actions and external effects](0100-mcp-canvas-lifecycle-and-material-staging.md)
