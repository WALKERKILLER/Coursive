# Local canvas files

Artifact-Version: 1
Status: Implemented
Approved-By: local deployment owner, explicit implementation request of 2026-11-28; upstream maintainer review pending

## Intent

Keep one canvas usable across installations when files arrive at different times or students edit offline. Provide the same canvas tools to the built-in assistant and authorized desktop agents.

## Contract

The document API continues to exchange a versioned canvas and its base hash. The store represents material identity separately from the ID of each card displaying it. Opening a canvas records a visit in the local index. A read for search, background refresh or an assistant has no effect on recent use.

The split representation has immutable, content-addressed change records. Each change names its parent revisions and the parts it updates. Card metadata, connections, plugin objects, bounded groups of strokes and Markdown bodies have separate files. The identifier of each entity survives export. A card's revision identifies the body that belongs to that revision. The reader accepts a change only when all parents and referenced files are complete and verified. A deletion is an explicit change. Concurrent versions remain recoverable, including an edit concurrent with deletion.

Course and standalone canvases persist only as a split file set. The reader serves the last verified complete change during a partial transfer and refuses writes until the complete set arrives. A canvas without a split file set opens from the `study-canvas.json` document that earlier releases wrote; its first save publishes the split set from that content and leaves the document in place. Once the split set exists it is authoritative, so later edits made by an earlier release on another device are not read. A new lesson with neither has its default canvas. Export a specific head when recovering an independently changed card.

[Storage decision](../decisions/0048-versioned-canvas-parts.md) · [Independent document scope](0033-canvas-documents-and-pdf-ink.md)

### Data boundaries

The split store is the only portable canvas persistence. Each new JSON part declares `schemaVersion`. Card, edge, stroke and draft identity uses the entity ID rather than a filename or device path. The full-document API still uses `version` for the canvas feature level. Go, Flutter and the desk tools check the same [contract fixture](fixtures/canvas-schema.json).

- Board state holds durable layers and document metadata. The view scale and offset, selection, hover, resize and drag previews live in memory. Changing the camera alone does not create a revision. Each installation remembers its last offset and scale per canvas in its own preferences (`study.viewport.v1:<canvas id>`) and reopens the canvas there unless it was opened at a card; the view never travels with the canvas.
- Card records separate Markdown bodies from metadata. Material descriptors distinguish originals, durable representations and course-library references. All local references are POSIX paths relative to the library. A PDF's page-image cache is hidden from backup and folder sync. Missing originals leave the card, extracted text and known source location available.
- A location distinguishes UTF-16 ranges, millisecond spans, PDF page numbers and normalized rectangle coordinates. An edge stores both card IDs and optional local sides. Card rotation uses radians.
- A draft file contains its proposal, captured positions and origin. Its decision exists only in the split change history. Accepting, discarding or undoing a proposal keeps existing ink blob references and bytes. Unchanged cards, edges and plug-in parts retain their existing digest. Moving a card updates its stored coordinates and keeps its Markdown and anchor data.
- Verified earlier split commits retain their original hashes. The current reader projects only durable state from those commits. New commits store the versioned parts, and an old split branch remains recoverable while another device is offline.

Flutter keeps a device-private recovery snapshot of unsaved committed edits when a save fails, the app backgrounds or the board closes. A recovered board opens from the local snapshot while the daemon is checked. An exact revision and content address allow normal saving. If the daemon has advanced, identical durable content settles an already committed save. Different content requires a version choice. An assistant batch applied or undone since the open copy was read is the exception: its cards, connections and strokes are merged into the open document by ID, and local edits are saved on top. The version choice remains when an unsaved edit and the batch change the same content. Leaving a board after an ordinary save failure requires a successful checkpoint of the latest local edits. Known revision rejections still require resolution. A confirmed save or adopting a decoded remote version clears the recovery snapshot, which excludes view state.

### Canvas assistant sessions

Opening an assistant session grants one task access to the visible cards in one named canvas. The local host issues a temporary credential. Both the built-in canvas assistant and an external ACP client call the same map, slice, locate and proposal handlers. The credential grants no filesystem path, session creation, acceptance or undo. A proposal can include text cards, moves and connections. The host assigns the task identity. Repeating an identical submission returns the existing proposal. A changed submission requires a fresh task.

A desktop harness can register a local stdio MCP server using Node and the installed agent's `src/desk-mcp.mjs`, with no credential arguments. An external ACP client can pass the same command as a session MCP server. The harness runs its own model and tool loop. Opening a desktop canvas publishes a view-scoped pairing descriptor in the private daemon data directory. A client reads the current map to bind a task. Closing or replacing the view revokes its external grants. An idle view lease expires after 45 seconds without a renewal. A replacement view requires reading its map again. The local descriptor is excluded from the portable library. Application-side approval is required for each proposed batch.

While a desk assistant reads a card through `source_slice`, the daemon publishes `desk_reading` (`kind`, `id`, `task`, `card`, `origin`). The open canvas lights that card with who is reading it; the light fades six seconds after the last read. Nothing is saved.

Scheduled study sessions submit to this same review queue under the [scheduled access contract](0003-scheduled-agent-tasks.md). The pending batch is separate from the working canvas. At acceptance the application checks the affected positions, editable layers, object identities and both endpoints of every connection again. It applies a complete batch and its decision in one document revision. A later undo removes only the changes still attributable to that batch. Each decision records when it was made (`at`, Unix seconds). The draft list returns pending drafts first, then accepted and undone ones from the latest; discarded drafts are left out. The organizing dialog shows that history, with undo for accepted batches and the number of later edits an undo kept. User-created references, marks and edits keep the affected objects in place. World-space ink is drawn at the student's original coordinates. A card carrying world-space anchored ink stays at its current location during agent layout. The user can move the card and its ink together using the normal transform tool.

Focused Markdown reading uses one small position record per workspace, material and installation. The latest reading action may move backward. Folder and personal library sync carry these records alongside the relevant workspace. Reading does not change a canvas revision, source Markdown, or ink. A matching section and passage take precedence over proportional scroll on a different screen. Existing tutor bookmarks retain their plugin contract.

## Plan

Keep the canvas HTTP document format. Add versioned parts behind the library storage interface, focused reading positions alongside each canvas, and scoped assistant sessions through the daemon.

## Verification

Test split histories with complete and interrupted transfers. Edit different cards and the same card from two offline copies, then check that edits and original ink remain recoverable. Verify canvas tool scope, draft replay and undo, and resume a Markdown passage on a second installation.

## Evidence

[Version history and interrupted transfer tests](../../daemon/internal/canvasfiles/store_test.go) · [Earlier single-document canvases](../../daemon/internal/library/study_canvas_test.go) · [WebDAV conflict tests](../../daemon/internal/datasync/canvas_parts_test.go) · [Draft tests](../../daemon/internal/library/desk_drafts_test.go) · [Reading position tests](../../daemon/internal/library/study_reading_test.go) · [Canvas route tests](../../daemon/internal/server/study_canvas_test.go)
