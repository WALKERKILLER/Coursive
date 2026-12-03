# Retire historical canvas readers

## Status

Accepted

Class: simplification

## Context and Problem Statement

The project owner accepts resetting historical canvas state while preserving original course materials. Several readers, route families and card discriminators currently give the same material different behavior depending on where it originated.

## Decision Drivers

Preserve source materials and current ink and plugin behavior. Make a library with an obsolete board usable without reconstructing its history.

## Considered Options

- Keep parallel readers and convert on access.
- Migrate every board on startup.
- Introduce a single document contract and leave obsolete boards on disk.

## Decision Outcome

Adopt a single document contract accessed by canvas ID. Identify obsolete documents before editing. Course recordings and imported recordings share a video card. Their available metadata determines whether the reader offers subtitles and bookmarks.

## Pros and Cons of the Options

Parallel readers keep old boards editable at the cost of preserving multiple implementations. Startup migration rewrites files and introduces partial-upgrade recovery. Leaving old boards on disk gives up editing their old layout and keeps the underlying materials recoverable.

## Links

- [Canvas contract](../specs/0036-canonical-canvas.md)
- [Notebook history reader](0044-split-notebook-read-compatibility.md)
