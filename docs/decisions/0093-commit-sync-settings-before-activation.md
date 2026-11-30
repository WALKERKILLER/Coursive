# Commit sync settings before activation

## Status

Accepted

Class: architecture

## Context and Problem Statement

The daemon applied sync settings in memory before writing them to disk. A write failure appeared to succeed. After restart the daemon could reconnect to the account the user thought they had disconnected.

## Decision Drivers

A settings response must agree with what the daemon will load on restart. Pending automatic work and the sealed connection must stay usable after a failed write.

## Considered Options

- Apply settings immediately and restore the previous state after a write failure.
- Commit the candidate settings before changing live state.

## Decision Outcome

The sync service prepares a candidate under its existing config mutex and writes it with the shared file publisher. Live settings, decoded credentials and automatic scheduling change only after a successful commit. Connection probes retain their current behavior. The existing transfer gate still controls which connection can start a round.

## Pros and Cons of the Options

One file owns the connection and its sealed credentials. The config mutex covers the small write and prevents a background state update from publishing a stale snapshot. A failed write keeps the running connection usable and gives the client an error it can display.

## Links

- [Data sync contract](../specs/0014-data-sync-and-backup.md)
- [Sync settings owner](../../daemon/internal/datasync/service.go)
- [HTTP fault-injection regression](../../daemon/internal/server/folder_integration_test.go)
