# Local canvas files

Artifact-Version: 1
Status: Approved
Approved-By: local deployment owner, explicit implementation request of 2026-11-28; upstream maintainer review pending

## Intent

Keep one canvas usable across installations when files arrive at different times or students edit offline. Provide the same canvas tools to the built-in assistant and authorized desktop agents.

## Contract

The document API continues to exchange a versioned canvas and its base hash. The store represents material identity separately from the ID of each card displaying it. Opening a canvas records a visit in the local index. A read for search, background refresh or an assistant has no effect on recent use.

The split representation has immutable, content-addressed change records. Each change names its parent revisions and the parts it updates. Card metadata, connections, plugin objects, bounded groups of strokes and Markdown bodies have separate files. The identifier of each entity survives export. A card's revision identifies the body that belongs to that revision. The reader accepts a change only when all parents and referenced files are complete and verified. A deletion is an explicit change. Concurrent versions remain recoverable, including an edit concurrent with deletion.

Migration starts with a verified reconstruction on a copy and retains the original. A rollback reconstructs the latest complete changes and preserves other complete heads. Older applications keep access to an exported document. Partial transfers, unsupported formats and failed verification leave the last complete data available.

[Storage decision](../decisions/0048-versioned-canvas-parts.md) · [Independent document scope](0033-canvas-documents-and-pdf-ink.md)

### Canvas assistant sessions

Opening an assistant session grants one task access to the visible cards in one named canvas. The local host issues a temporary credential. Both the built-in canvas assistant and an external ACP client call the same map, slice, locate and proposal handlers. The credential grants no filesystem path, session creation, acceptance or undo. A proposal can include text cards, moves and connections. The host assigns the task identity. Repeating an identical submission returns the existing proposal. A changed submission requires a fresh task.

A desktop harness can register a local stdio MCP server using Node and the installed agent's `src/desk-mcp.mjs`, with no credential arguments. An external ACP client can pass the same command as a session MCP server. The harness runs its own model and tool loop. Opening a desktop canvas publishes a view-scoped pairing descriptor in the private daemon data directory. A client reads the current map to bind a task. Closing or replacing the view revokes its external grants. An idle view lease expires after 45 seconds without a renewal. A replacement view requires reading its map again. The local descriptor is excluded from the portable library. Application-side approval is required for each proposed batch.

The pending batch is separate from the working canvas. At acceptance the application checks the affected positions, editable layers, object identities and both endpoints of every connection again. It applies a complete batch and its decision in one document revision. A later undo removes only the changes still attributable to that batch. User-created references, marks and edits keep the affected objects in place. World-space ink is drawn at the student's original coordinates. A card carrying world-space anchored ink stays at its current location during agent layout. The user can move the card and its ink together using the normal transform tool.

Focused Markdown reading uses one small position record per workspace, material and installation. The latest reading action may move backward. Folder and personal library sync carry these records alongside the relevant workspace. Reading does not change a canvas revision, source Markdown, or ink. A matching section and passage take precedence over proportional scroll on a different screen. Existing tutor bookmarks retain their plugin contract.

## Plan

Keep the canvas HTTP document format. Add versioned parts behind the library storage interface, focused reading positions alongside each canvas, and scoped assistant sessions through the daemon.

## Verification

Test migration and rollback with complete and interrupted transfers. Edit different cards and the same card from two offline copies, then check that edits and original ink remain recoverable. Verify canvas tool scope, draft replay and undo, and resume a Markdown passage on a second installation.

## Evidence

[Version history and migration tests](../../daemon/internal/canvasfiles/store_test.go) · [WebDAV conflict tests](../../daemon/internal/datasync/canvas_parts_test.go) · [Draft tests](../../daemon/internal/library/desk_drafts_test.go) · [Reading position tests](../../daemon/internal/library/study_reading_test.go) · [Canvas route tests](../../daemon/internal/server/study_canvas_test.go)
