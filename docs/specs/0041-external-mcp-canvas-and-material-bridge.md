# External MCP canvas and material bridge

Artifact-Version: 1
Contract-Revision: 2
Status: Approved
Approved-By: deployment owner, 2026-12-06

## Intent

A learner can start with Coursive open and no active canvas, find a course, gather local evidence and review an external assistant’s proposed handout in the canvas. The desktop app remains the place where the learner accepts structural proposals and explicitly consents to cloud processing.

## Contract

### Discovery and evidence reads

The existing `canvas_map`, `source_slice`, `locate` and `propose` calls and the active-desk descriptor remain compatible. While the app runs, an app-level descriptor allows discovery before a canvas opens. The bridge uses literal HTTP loopback at `127.0.0.1` or `[::1]`, refuses redirects and issues a short-lived, revocable grant limited to the session, requested capabilities and authorized course or canvas. The stdio process receives only the discovery or session grant. The daemon owner token stays outside its environment, files, arguments and requests. Under the default policy, discovery only lists catalog metadata, submits requests for learner review and reads their status. Search snippets, passages and workspace bindings require a learner-authorized canvas and its current focus epoch. Binding the active view requires both a live authenticated discovery session and permission under the device policy. Restart, expiry and revocation invalidate old grants.

Under the default policy, after the learner approves an open or a create-and-open, the foreground focus acknowledgment binds that same session. Both the original canvas tools and the material tools can use the binding immediately. Successful workspace activity while the same view remains focused slides the idle deadline by 30 minutes. The learner can select **Trust this canvas for this session** at approval to use a 60-minute idle window. The absolute lifetime from issuance is two hours, or four hours for a trusted workspace. Workspace activity never extends the catalog grant. A successful write returns its committed result even when the lease lapses before renewal. Catalog discovery, status polling, foreground heartbeats and invalid requests do not extend the workspace lease. Switching away invalidates the view even if the learner later returns to the same canvas. The canvas menu lists active external sessions and lets the learner revoke a session immediately. A trusted lease grants no additional operation or consent.

### Device-local trust

The owner selects one policy in Settings. The daemon writes it atomically in the private runtime directory and reads it on startup. An installation-key HMAC authenticates the saved policy. Missing, unsigned, modified or unrecognized policies default to `ask`. The modes change navigation and binding only.

| Mode | Authority granted to paired local clients |
| --- | --- |
| `ask` | Creation and first access to a canvas require foreground review. A valid binding may reopen the same view. |
| `canvas` | Remember the selected foreground canvas or the next explicitly approved target. Only `open_canvas` may skip review for that ID. The owner can explicitly include one of that canvas’s linked courses. The daemon checks current course membership when opening a target. |
| `full` | A live authenticated catalog session may exchange the current foreground descriptor for a view-bound grant and follow focus changes. Create and open may proceed immediately. Reads and draft submission require the current view. Imports and folder organization can write local files into its materials directory immediately. |

Every policy change revokes previously issued app sessions and workspace grants, clears evidence handles, and cancels pending requests. Revoking from either the canvas menu or Settings persists `ask` and forgets saved scopes. Reattachment requires fresh approval. Editing a course selection preserves its remembered canvas. The owner credential and literal loopback are required to change policy. An external client cannot select a mode. Old view handles fail after focus changes. Downloads, schedule writes and per-file cloud consent still require foreground review in every mode. A proposed edit remains a pending batch and keeps the existing base, ink and undo protections.

Settings reads the device-local JSONL journal of writes and approval transitions across restarts. It retains up to 2,048 entries for 30 days. Entries contain the time, operation, target, result and a bounded summary. Imports include the count and up to five basenames. Read polling, full paths, document text and credentials are excluded. See the [device trust decision](../decisions/0102-device-local-external-assistant-trust.md).

### Read operations

| Read operation | Result |
| --- | --- |
| `list_canvases(query?, course_id?, offset?, limit?)` | Bounded metadata for accessible standalone and course canvases. |
| `list_courses(query?)`, `list_lectures(course_id, query?)` | Synced courses and dated lessons, with local recording and transcript readiness. |
| `list_folder(canvas_id?, path?, query?)` | Entries relative to the authorized materials root. |
| `search_library(query, course_id?, canvas_id?, kinds?, limit?)` | Bounded FTS5 results from transcripts, prepared courseware and canvas cards. Parsed text must match the current original fingerprint. |
| `read_transcript(lecture_id, from_ms?, to_ms?)`, `read_material_passage(canvas_id, path, offset?, limit?)` | A bounded passage plus a host-issued anchor. Recording coordinates use milliseconds and text offsets use UTF-16. Missing, unprepared and changed originals return distinct outcomes. |

A search hit is a discovery result. An actual `source_slice`, transcript or material-passage read can issue an opaque authenticated anchor. The host binds the grant/session, authorized canvas and resource identity, kind, exact read range or page, fingerprint and expiry. When `propose.add` supplies `sources[]`, the host verifies every anchor and the current original before staging. Forged, unread, expired, cross-session, cross-canvas or changed evidence rejects the batch with an actionable reason. The stored draft carries host-verified evidence. Acceptance rechecks the source version and the canvas base. An accepted card keeps a durable source location; following it later rechecks the original. Rotating a live grant does not erase an accepted card’s provenance. See [host-issued evidence markers](../decisions/0029-host-issued-evidence-markers.md).

### Foreground actions and local materials

Tier 1 runs navigation within an already authorized view, confined imports and folder organization immediately. Under the default policy, creation requires foreground approval showing title, course association and opening preference. Opening a new target requires approval naming its title and ID, even when it is already focused. The device-local trust policy above defines the opt-in navigation exceptions. A switch is delivered to the foreground app and acknowledged by its actual focus before a workspace grant is issued. A completed request returns its receipt; retrying the same request ID does not repeat the change. An absent valid target subdirectory is created component by component. Created directories and imported copies share one reversible receipt. Undo moves unchanged copies and empty created directories into recovery; occupied paths, edited copies and all originals survive. Tier 2 keeps the canvas proposal preview and explicit batch acceptance. Accepted batches and folder receipts enter the canvas toolbar / Cmd+Z history in edit order. Navigation leaves the reading area clear. Tier 3 requires explicit foreground review of downloads and schedule writes, with independent per-file cloud consent.

- `create_canvas(title, course_id?, open_in_app?)` creates a standalone or course-linked canvas. `open_canvas(canvas_id)` switches the foreground workspace. A requested open must complete before returning an active binding with `canvas_id` and `base`.
- `import_materials(canvas_id?, paths[], target_subdir?)` copies regular files into the target materials tree using the [course-material folder contract](0039-course-material-folders.md). It validates supported formats, deduplicates within the allowed destination by content hash, records individual outcomes and refreshes the index for the drawer’s material picker. Source bytes remain at their original paths.
- `organize_folder(canvas_id?, ops[])` supports mkdir, move and rename within one materials tree. It records reversible operations, protects collisions and leaves existing content in place on conflict. After a restart or a new grant, the same client request identity within the reauthorized canvas returns its recorded outcome. Reuse with different inputs is a conflict. The bridge exposes no delete operation.

The batch limits are **32 explicitly selected regular files, 128 MiB per file and 256 MiB in total**. Directory recursion, special files and symlink or reparse-point traversal are rejected. Canonical resolution and an identity check on the opened file protect both reads and publication if paths change after validation. Limits apply to streamed bytes as well as initial metadata. Destination writes are confined to the bound materials root. The daemon rejects source paths in OS configuration, keychains, credential stores or Coursive’s runtime data, including `/etc` and its canonical aliases, `~/.ssh`, `~/.gnupg`, `~/.aws`, `~/.kube`, macOS user and system Keychains, `~/.local/share/coursive`, and the actual platform-resolved Coursive data, private vault and credential directories. Windows and macOS equivalents receive the same checks. Rejection identifies the affected input without disclosing its contents.

Read-only `get_action_status(request_id)` returns pending, accepted, dismissed or expired to the originating session. Pending responses are immediate; accepted responses include the operation receipt and, for a foreground open, the confirmed canvas ID and base after its focus acknowledgment. Polling cannot approve or repeat a change. An expired navigation never grants access to an inactive canvas. A completed creation retains its receipt even if navigation times out.

### Draft materialization and undo

New external proposals and built-in organization drafts support `add.format` with values `markdown` and `text`. New authoring defaults to Markdown. Persist the normalized format in the staged operation before acceptance. Keep the existing `type: "text"` and store the explicit format on the new card. Preserve it through daemon and Flutter read, edit, save and reload. The card’s `markdownReader` recognizes that field and uses the shared reader for headings, emphasis, block quotes and lists. Plain cards retain their plain renderer. Assistant-authored Markdown blocks automatic remote images in the canvas, preview and focused reader. Local material handling retains its existing path checks.

New notes use a 380 × 260 canvas frame. Markdown exceeding 300 Unicode scalar values or containing at least six lines uses a portrait 600 × 850 reading frame. The add operation accepts width (240–1400) and height (120–1800) independently. The daemon rejects values outside those ranges and persists the resolved dimensions. Replay and undo use the original materialization version, including its geometry. Imported Markdown and long plain-text files open in a portrait frame. Image height follows the original aspect ratio, with 240–900 units of content and a 36-unit header.

A stored operation without a format uses the legacy materializer, including its 360 × 180 geometry and absent format marker, for accept, replay and undo. When replaying an existing request, normalize against its stored version before comparing operations. For a new draft, derive the expected card from its persisted operation version and acceptance geometry or store an equivalent canonical receipt. Undo retains the full card equality check, existing page-aspect normalization and protections for locked layers, edits, attached ink, edges and references. A changed title, text, format, position or size retains the learner’s card and reports its ID. Stage, accept and undo remain idempotent across restarts.

`add_material_card` references an existing PDF, image, Markdown file or local video inside the authorized materials tree. `add_lecture_card` references an existing synced lesson and represents a missing recording as pending download. Both use native card types, preserve originals and enter the same learner-reviewed batch as `add`. Only the foreground app may accept, reject or undo a draft.

### Preparation and scheduling

`request_lecture_download(lecture_ids[], kinds?)` stages a download for foreground confirmation and then reuses the jobs queue. Existing paused downloads stay paused. `request_material_prepare(canvas_id, path, action, range_ms?)` requests local `asr_clip` or `asr_full` using the configured local sherpa-onnx recognizer, or cloud `mineru` parsing. Local transcription starts on this device after one foreground confirmation. The cloud path requires separate, explicit consent identifying each file, size, current fingerprint, provider and destination. Both confirmations pin the credential fingerprint, parsing options and file identity. The upload confirmation warns when the receiver is outside the MinerU service domain. A credential change invalidates the request before any file bytes are sent. Dismissal or a changed file or destination prevents transmission. A drawer selection, local import or proposed card grants no cloud permission. `list_schedule(from?, to?)` reads entries for courses linked to the authorized canvas. Discovery alone cannot read the calendar. `propose_schedule` stages an addition for review. An accepted addition returns an owner-only undo receipt. It can remove the unchanged row after a restart. Duplicate matches and learner edits are protected. Scheduled contexts retain their existing read-only or draft-only capabilities. Deleting originals, canvases or memories, writing the credential vault and externally accepting drafts remain unavailable.

## Plan

1. Extend app-level discovery, grant scoping, catalog and evidence reads, then add learner-approved creation and binding acknowledgments for the target canvas.
2. Add confined material import and folder receipts, versioned Markdown and media draft operations, evidence verification, and confirmed preparation, download and schedule requests.
3. Connect foreground SSE events to canvas navigation, explicit review and toolbar undo. Extend the desk preview to show Markdown, native media and clickable verified sources. Update the canvas, architecture and features references.

## Verification

- Exercise the [sliding lease and explicit review contract](../../daemon/internal/server/desk_lease_test.go) under default and trusted sessions. Verify renewal, idle expiration, focus changes, owner revocation and separation from cloud, calendar, download and draft consent.
- Exercise IPv4 and IPv6 loopback, blocked redirects, expired and cross-scope grants, operation retries and compatibility with all four original calls. Verify the stdio process uses scoped credentials throughout.
- Use Go temporary directories for sensitive paths, symlink escapes, source replacement, bounded streaming, same-hash duplicates, concurrent retries, collision-safe undo and unchanged source bytes. Use fake cloud and job providers to prove that denial or a fingerprint change sends zero bytes.
- Extend [desk draft tests](../../daemon/internal/library/desk_drafts_test.go) with serialized legacy pending and accepted fixtures, and new Markdown and explicit plain drafts. Exercise accept, restart, retry, undo, edited cards and attached ink. Verify unchanged cards undo and modified cards survive with retained IDs.
- Flutter widget tests must reach the shipped [card reader](../../app/lib/features/study_canvas/study_material_reader.dart) through the accepted document. Assert rendered heading, bold and quote content, readable long-form size, inner scrolling and complete text after reload. Exercise a legacy plain card, a new Markdown card, and the retained-card undo result.
- Run an isolated end-to-end flow from no open canvas through course discovery, reviewed creation, immediate scoped import into a new subdirectory, search and source reads, a staged handout with verified sources plus PDF and lecture cards, a proposed download and foreground acceptance. Verify the new material appears in the drawer picker and a source click reaches the quoted range. Run the repository gates and the Go race, Node and Flutter suites.

## Evidence

The deployment owner approved reversible-first execution, the import limits and the evidence/cloud consent boundaries. The [accepted architecture decision](../decisions/0100-mcp-canvas-lifecycle-and-material-staging.md) records the alternatives.

The [session approval example](../images/canvas-session-trust.png) illustrates the optional trust choice.
