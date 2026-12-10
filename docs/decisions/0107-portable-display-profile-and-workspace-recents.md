# Carry display profiles and workspace preferences with learning data

## Status

Accepted
Class: architecture

## Context and Problem Statement

Opening the same library on a second device could show a different greeting, course order and recent canvases. A Flutter preference containing an absolute image path cannot identify an avatar on another device.

## Decision Drivers

Support offline startup, portable backups, independent display settings and recovery of existing profiles, including on devices where Flutter and the daemon have different filesystem views.

## Considered Options

1. Replicate application preferences and device paths.
2. Let the daemon own a portable display profile and exchange explicit learning-state records.
3. Keep each device's home independent.

## Decision Outcome

Choose option 2. Clients mirror the display profile for offline use and transfer image bytes through the authenticated API. Store each image under its content hash. An empty daemon can adopt the existing client profile. Merge explicit visits by latest open time and course preferences as a timestamped unit, including resets. Restore course identities before applying preferences.

## Pros and Cons of the Options

Replicating application preferences would expose device-specific paths and couple the exchange to one client. Explicit records require validation and a migration but work across storage layouts. Independent homes avoid conflicts at the cost of losing continuity.

## Links

- [Data sync and backup](../specs/0014-data-sync-and-backup.md)
- [Full-library exchange](../specs/0023-course-folder-sync.md)
