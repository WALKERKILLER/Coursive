# Replicate one personal library through device manifests

## Status

Accepted

Class: architecture

## Context and Problem Statement

The WebDAV and selected-course engines use different paths and deletion rules. A new notebook or an unclassified assistant session can be absent from a selected-course exchange. Devices can save offline or receive a manifest before its payloads.

## Decision Drivers

Preserve portable state without copying account secrets. Allow each device to publish independently and receive files in any order. Protect working copies during incomplete transfers.

## Considered Options

1. Maintain separate course-folder and WebDAV protocols.
2. Serialize all writers through a shared WebDAV manifest.
3. Use one content-addressed exchange with independent device manifests over three transports.

## Decision Outcome

Choose option 3. Device clocks establish causality. Concurrent ordinary writes use a deterministic millisecond ordering, while append logs and canvas parts retain independent records. One scope maps working paths directly. Credentials and transport handles stay on the originating device. Legacy directories supply existing data without inferring deletes from their old selections.

## Pros and Cons of the Options

Separate engines retain existing clients but implement incompatible merge rules. A shared manifest requires cross-device locking. Per-device manifests avoid a shared writer and require readers to retain causal history.


A new device reads device manifests and verifies payloads before installation. Per-device publication needs no shared manifest lock. A concurrent ordinary-file loser disappears from the working view. Immutable objects and backups remain available independently. Keep causal frontier metadata so observing a concurrent winner does not erase a still-relevant competing operation.

## Links

- [Data and backup](../specs/0014-data-sync-and-backup.md)
- [Exchange protocol](../specs/0023-course-folder-sync.md)
- Replaces the synchronization choices in [0012](0012-webdav-sync-with-a-shared-manifest.md) and [0021](0021-course-folder-sync-with-device-manifests.md).
