# Compare task snapshot versions before publication

## Status

Accepted

Class: architecture

## Context and Problem Statement

The local scheduler originally used the task snapshot loaded at startup. A later task edit could erase a restored snapshot. An invalid file could look like an empty scheduler, and the next publication could erase the only copy.

## Decision Drivers

Keep task validation and run admission in the assistant host. Preserve the index and public API. Order publication with sync and restore as well as other task operations. Keep scheduled runs behind a committed handled time.

## Considered Options

- Restart the assistant after every local edit or received task snapshot.
- Reread tasks in Node and publish without a cross-process precondition.
- Compare the read version with disk inside the daemon's operation gate.

## Decision Outcome

Node validates the current snapshot and computes its digest from the same bytes. Its existing queue serializes operations using that snapshot. The daemon compares the expected digest under the existing operation gate before publishing the replacement. A conflict leaves the current file intact. The next explicit edit or scheduled check reevaluates against disk.

## Pros and Cons of the Options

Restarting costs active assistant work and leaves a gap before shutdown. Rereading in Node reduces the stale window but leaves an interval between read and write. Conditional daemon publication closes that interval for app-managed writers and keeps the user's format. A long transfer may defer a task write or scheduled admission.

## Links

- [Task scheduler contract](../specs/0003-scheduled-agent-tasks.md)
- [Daemon task index publication](../../daemon/internal/datasync/task_index.go)
- [Backup restore interleaving regression](../../daemon/internal/server/task_index_test.go)
