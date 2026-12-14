# Learning selections and plugin services

Artifact-Version: 1
Status: Implemented
Review: Upstream approval pending for the selection contract and [decision 0116](../decisions/0116-selection-context.md).

## Intent

Share a single, bounded selection with the action the learner chooses. Manifest API 3.x treats the legacy 3.0.0 declaration as ^3.0.0. Keep the [plugin fabric](0031-plugin-fabric-core.md), [UI extensions](0032-ui-extension-protocol.md) and [source provider](0024-source-provider-plugins.md) wire versions. Declaring a capability neither grants access nor initiates a transfer.

## Contract

### SelectionContext

The host constructs a closed object with a nonempty opaque `card_id`, a `kind`, a nonblank `quote` (at most 8192 UTF-16 units) and exactly the fields below. References are local IDs of at most 256 ASCII letters, digits, dots, underscores, colons or hyphens. No file path, credential, stream URL, surrounding document, image or ambient conversation crosses the slot boundary. Integers are nonnegative, JavaScript-safe numbers with no fractional part. This includes JSON `1.0`.

| kind | Additional fields |
|---|---|
| markdown | `utf16_range` is a half-open pair of offsets into the card text |
| pdf | `page` starts at 1, `utf16_range` indexes the page text, `rects` contains 1–1024 normalized [left, top, width, height] boxes on the displayed rotated page without margins |
| subtitle | `media_ref`, `start_ms` and exclusive `end_ms` identify a nonempty segment. Optional `sentence` is the single current cue containing the quote, limited to 8192 UTF-16 units |

A range spans exactly the UTF-16 length of its quotation. Each box has positive size and stays inside the unit square. Reject mixed or unknown fields. Structural validation never replaces source verification. A stale PDF range needs a fresh selection under [the PDF contract](0033-canvas-documents-and-pdf-ink.md).

### Slots and services

`selection.actions`, `canvas.card.actions` and `canvas.overlay` combine as lists. `canvas.card.renderer` is keyed by plugin and renderer ID. Only the owning plugin may render its object. Overlay input remains passive outside an explicitly selected tool. A missing renderer leaves the stored fallback available. Actions can propose writes through existing approval and undo only.

Service requirements retain the object form. A required string such as `speech.speak@1` expands to service `speech.speak` and compatible range `^1`. Providers declare exact semantic versions. Resolution, grants and local-to-cloud consent follow the fabric resolver.

- `document.parse@1` accepts a rooted document reference, an inclusive one-based page range and mode `precise` or `flash`. It returns ordered pages with `page` and `markdown`. Preserve the original and its working copy. Require upload review and confirmation before sending any bytes to a remote provider.
- `speech.speak@1` accepts text and an optional language tag, prefers an offline voice and reports completion or an unavailable voice. Missing local support never authorizes a network call.

### Optional source capabilities

A source may advertise `capabilities` in its manifest. The provider must also announce a capability at initialization before the host calls it. Omission preserves the protocol 1 course flow. The optional methods use the existing JSON-RPC errors, vault and host restrictions.

- `url_import` enables `url.match({url})` returning `matched` and `url.resolve({url})` returning a stable `media_ref`, title and optional audio and video descriptors. Only the daemon handles expiring media URLs.
- `subtitles` enables `subtitles.list({media_ref})` returning tracks with ID, language and revision, and `subtitles.fetch({media_ref,track_id})` returning timed text cues. Cache per provider, media, track and revision. Prefer captions, then audio transcription. Full video caching requires explicit choice.

## Plan

Validate the additive manifest and context across all hosts first. Bind the consumers independently using the existing resolver, action bridge and source supervisor. Keep existing files readable throughout.

## Verification

Run the shared manifest and selection cases in Go, Node and Flutter, including astral characters, malformed geometry, mixed selections, invalid modes, optional source capabilities and older manifests. Run the full test suites and governance gates.

## Evidence

[Manifest cases](../../daemon/internal/pluginfabric/testdata/cases.json) and [selection cases](../../daemon/internal/pluginfabric/testdata/selection/cases.json) exercise the wire boundaries. Runtime outlets, providers and RPC handlers require separate integration evidence.
