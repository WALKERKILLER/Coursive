# Guard confirmed schedule removals in the daemon

## Status

Accepted

Class: architecture

## Context and Problem Statement

The assistant checked a pending deletion against a schedule list and then issued an unconditional delete. A user edit between those operations could be lost. The capped list could also hide a valid target.

## Decision Drivers

Remove only the assistant-created entry the user confirmed. Keep regular app deletion and assignment hiding on their existing paths. Remain compatible with saved confirmation cards.

## Considered Options

- Continue checking the list in the assistant before the ordinary delete.
- Verify the confirmed row in the daemon's deletion transaction.

## Decision Outcome

The assistant passes the confirmation's row snapshot to the daemon. The guarded endpoint requires an assistant-created entry. It compares persisted fields in the same transaction that updates the index and file, while display labels may change independently. A changed entry returns a conflict. An already absent entry is settled without another write or event. The app's ordinary delete uses the same local writer without the assistant precondition.

## Pros and Cons of the Options

Reading the list cannot protect a later write. The guarded endpoint makes the check and write indivisible. An older daemon rejects that endpoint, so a mixed-version install cannot bypass the check. Existing serialized confirmation snapshots remain usable.

## Links

- [Schedule handlers](../../daemon/internal/server/plan.go)
- [Schedule HTTP regressions](../../daemon/internal/server/schedule_persistence_test.go)
- [Stored card regressions](../../agent/src/workspace-writes.test.mjs)
