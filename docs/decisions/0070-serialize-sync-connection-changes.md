# Serialize sync connection changes

## Status

Accepted

Class: architecture

## Context and Problem Statement

A sync round publishes the receipt of an agreed file version and a final status. Changing its connection midway can attach those results to a different connection. Plain WebDAV and course-folder sync also interpret different manifests at the same NAS address.

## Decision Drivers

Keep one connection throughout a round. Bind the file baseline to its protocol and account. Keep read-only status and the automatic scheduling preference responsive.

## Considered Options

- Discard results whose connection changes during a round.
- Serialize connection changes through the existing transfer gate.
- Cancel and unwind transfers whenever settings change.

## Decision Outcome

Configure and disconnect take the transfer gate also used by sync and restore. A competing mutation returns the existing busy conflict. Sync selects its transport inside the gate. A new protocol, address, directory or account starts the plain WebDAV baseline empty. Course-folder causal history remains separate and keyed to its library marker.

## Pros and Cons of the Options

Dropping stale results leaves some effects with no local receipt. Canceling can still leave a partially completed group. Serialization gives completed transfers one owner and lets the caller retry a settings change after the current operation.

## Links

- [Shared sync operation gate](../../daemon/internal/datasync/service.go)
- [Transport switch regressions](../../daemon/internal/datasync/datasync_test.go)
- [Protocol switch incident](../postmortems/0013-sync-connection-baseline-scope.md)
