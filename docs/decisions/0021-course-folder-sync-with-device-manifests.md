# Course folder sync uses immutable objects and device manifests

## Status
Superseded by [0104](0104-full-library-sync.md)
Class: architecture

## Context and Problem Statement
Course metadata and files could arrive out of order.

## Decision Drivers
Offline edits and private indexes.

## Considered Options
Mirror the database, share a manifest or publish one per device.

## Decision Outcome
Devices published immutable objects and manifests for selected courses.

## Pros and Cons of the Options
Database mirroring could not merge concurrent SQLite transactions. A shared manifest could fall out of sync with mutable files or let one device overwrite another's edits. Per-device manifests preserved conflicts at the cost of a local object cache.

## Links
[Full-library exchange](../specs/0023-course-folder-sync.md) · [Transport choice](0041-course-exchange-transports.md)

- [WebDAV (RFC 4918)](https://www.rfc-editor.org/rfc/rfc4918)
- [Android directory access](https://developer.android.com/training/data-storage/shared/documents-files)

## Amendment: direct WebDAV, no second sync client
Coursive accessed the NAS folder directly over WebDAV to avoid requiring a second sync client. Local folders and Android SAF remained fallbacks. [0041](0041-course-exchange-transports.md) supersedes this transport restriction and retains the immutable objects and per-device manifests.
