# Keep transcript suggestions as a readable archive

## Status

Accepted

Class: architecture

## Context and Problem Statement

The canvas recording reader provides lecture playback and subtitles. The separate review panel has been retired. Existing courses can still contain annotations from completed or interrupted reviews and their original transcript.

## Decision Drivers

Preserve saved suggestions, dismissals, original timing and usage records. Avoid running a paid model job without an active product entry point. A historical suggestion must remain attributable to the transcript that produced it.

## Considered Options

- Retain the full review job and its write API.
- Remove the archive reader with the job.
- Keep authenticated archive reads and retire job creation and writes.

## Decision Outcome

The daemon reads the lecture-local archive and checks its fingerprint against the current source segments. An unfinished checkpoint is reported as interrupted. Reading performs no writes. The assistant host has no review worker to resume when it starts. The historical usage category stays available.

## Pros and Cons of the Options

Keeping the worker would also keep an independent path for sending transcript and OCR excerpts to a model. Removing the reader would strand existing annotations behind a private disk format. The archive reader preserves access, although it cannot create suggestions or change dismissals.

## Links

- [Original sidecar decision](0015-transcript-review-as-sidecar-annotations.md)
- [Course catalog and transcript archive contract](../specs/0018-library-and-transcript-review.md)
