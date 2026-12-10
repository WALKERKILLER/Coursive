# Apply reversible local actions and review external effects

## Status

Accepted

Class: architecture

## Context and Problem Statement

External assistants need to discover coursework when no canvas is open and propose notes from local evidence. The daemon owns originals and credentials. The desktop app can show the learner an action in context, including its destination, file identity and consequences. In a study session, repeated local confirmations interrupted navigation and imports, and the persistent undo snackbar covered the handout. The same request can arrive twice, outlive a foreground switch or refer to a file which changed after discovery.

## Decision Drivers

- Preserve the existing desk tools, local-first library ownership and the distinction between a proposal and learner acceptance.
- Keep study attribution verifiable after a session ends and originals change.
- Let learners recover an ordinary local action and decide separately when a document may leave the machine.

## Considered Options

1. Run scoped lifecycle and folder actions immediately, record reversible edits in canvas history and review external effects separately.
2. Issue scoped requests, confirm them in the foreground and attach reversible receipts to completed local actions.
3. Keep the bridge tied to one open canvas and require manual navigation, import and source attachment in the app.

## Decision Outcome

Reversible-first execution uses three levels. Navigation within an authorized foreground view and confined, recoverable folder changes run immediately. The learner confirms all creations and each new target before navigation or grant issuance. Structural proposals stay in preview until the learner accepts a batch. Downloads, schedule writes and cloud preparation require foreground consent. Toolbar undo and Cmd+Z reverse a batch or folder receipt as one edit; ordinary navigation uses the app’s back stack. Discovery grants authorize catalog metadata and submission of requests for review. Content reads require separate workspace authority. Workspace grants constrain reads and proposals to a session and its permitted resources. The foreground app owns decisions and the daemon owns canonical file access, durable action receipts and source verification. Cloud processing requires a separate file-specific consent. The defaults and measurable limits are in [the external bridge contract](../specs/0041-external-mcp-canvas-and-material-bridge.md).

The host authenticates evidence at the point of an actual read and stores verified provenance with the staged operation. Accepting a proposal materializes a versioned card. Undo compares against that version, preserving the learner’s later edits and the ability to reverse legacy drafts. The bridge preserves the owner credential boundary and the existing scheduled-task authority.

## Pros and Cons of the Options

A single chronological undo history keeps the reading surface clear. Immediate execution reduces interruptions for navigation and repetitive local imports. An unexpected focus change or material copy still occurs before the learner can inspect the target, and undo may encounter intervening edits.

Foreground confirmation adds an interaction per batch and requires a pending-when-backgrounded state. It gives the learner a stable description of a requested change and keeps concurrent retries and per-file cloud consent auditable. Per-session grants and versioned receipts cost persistent metadata and explicit expiry handling.

Manual operation keeps external permissions narrow and has the least transport complexity. It prevents course discovery before opening a canvas and makes learners manually reconstruct which passage supports each proposed card.

## Links

- [External MCP canvas and material bridge](../specs/0041-external-mcp-canvas-and-material-bridge.md)
- [Host-issued evidence markers](0029-host-issued-evidence-markers.md)
- [Original ownership in course-material folders](0096-course-material-originals.md)
- [Preserving unaffected canvas parts in desk decisions](0078-preserve-unaffected-split-parts-in-desk-decisions.md)
