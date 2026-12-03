# Independent canvas documents and PDF ink

Artifact-Version: 1
Status: Approved
Approved-By: local deployment owner, explicit notebook and PDF editing requests; upstream maintainer review pending

## Intent

Allow a learner to create a canvas without a recording and annotate a PDF inside a material card. Preserve source PDFs, existing lecture workspaces, plugin objects and handwriting. This contract extends [lecture canvases](0019-lecture-study-canvas.md) and does not expand assistant write permissions.

## Contract

An independent notebook has an immutable random ID, a bounded nonempty title and an optional existing course ID. Its metadata, vector canvas and imported assets live under `notebooks/{id}/` in the library. Authenticated `GET/POST /api/notebooks`, `GET/PUT /api/notebooks/{id}/canvas` and `POST /api/notebooks/{id}/assets?name=…` use the same revision, size, rooted-path and atomic-save guards as lecture canvases. With `paged=1`, a notebook PDF import returns one paged `pdfdoc` card. Reopening reads the saved page, and `GET /api/notebooks/{id}/pdf-page?source=…&page=…` renders further pages from that notebook’s imported asset. Existing flattened page cards remain readable. The default import preserves individual page cards for older clients. Both Flutter and Node consumers support paged import and notebook page lookup. A standalone canvas contains no artificial lecture card; lecture canvases still require their lecture identity.

`GET /api/canvases?pack_id=…&q=…&limit=…` lists notebooks and lecture canvases with a saved canvas under canonical IDs `nb:{notebook}` and `lec:{lecture}`, pinned first, then by last opening on this device and last change. Each summary carries `id`, `kind` (`notebook` or `lecture`), `title`, `pack_ids` (the course), `pinned`, `card_count`, `pending_drafts`, `updated_at` and `last_opened_at` (seconds). `POST /api/canvases {title, pack_ids}` creates a notebook in at most one course; an empty title becomes 「未命名画布」. `PATCH /api/canvases/{id}` changes `title`, `pinned` and, for notebooks, `pack_ids`; `last_opened_at` records an opening like `POST /api/recent/canvases/{kind}/{id}`. Notebook edits keep fields of `notebook.json` this version does not know; lecture titles and pins live in the lecture folder's `canvas-meta.json`. `DELETE /api/canvases/{id}` removes a notebook folder, or a lecture canvas's parts, drafts and metadata while the lecture and its media stay; with `only_empty=1` it removes only an untitled notebook that was never saved or given files, and otherwise answers 409. Changes publish `canvas_changed` and `notes_changed`.

`GET /api/unified-search?q=…&canvas_id=…&pack_id=…&limit=…` returns transcript segments, notes, course material names and passages of parsed courseware (`kind`, `tier`, `pack_id`, `lecture_id`, `note_id`, `path`, `title`, `snippet`, `start_ms`, `offset`). Hits in the canvas's course or the given pack have tier 3 and come first; the rest have tier 4. A query is at most 1024 bytes and a limit at most 200 (default 40). Both clients expose these routes: `api.dart` and the assistant host's `daemon.mjs`.

The [uniform transform contract](0034-canvas-gesture-and-uniform-scale.md) owns format 7 and content scaling. Canvas format 6 adds finite free rotation (−π to π radians) and quarter turns on every built-in card. Formats 1–5 remain readable, including version-5 plugin objects; documents needing the new transforms serialize as version 6 so older clients reject them instead of silently dropping orientation. Locked and hidden objects remain protected. Existing material bounds and attached ink transform together; selection hit testing uses displayed geometry.

PDF cards offer vertical scrolling, horizontal paging or expanded sheets. Only vertical reading exposes right-margin growth. Touch navigation and pen input are distinct; controls consume contact instead of drawing through to the canvas. Completed ink and its live tail repaint independently, and erasing changes vector fragments before a coalesced save. Large seeks mount only visible pages, with an exact-extent regression guarding against a full-document render storm.

The first edit creates a sibling “批注版.pdf” working copy in `courseware/`; the source is unchanged. macOS uses a packaged pypdf helper with PDFKit. Windows packages the same working-copy editor with PDFium in its installer. Android uses PDFBox through a serial native executor with bounded scratch memory. Standard Ink annotations include appearance streams. Source hash, page count and current working-copy hash guard saves, which replace files atomically. Only Coursive-tagged annotations are replaced; other annotations remain intact. Right margins are 0%, 25% or 50%, cannot shrink, and are unavailable for already cropped pages. Reopening restores supported ink styles and coordinates. A changed working copy reports a conflict without overwriting it.

The macOS annotation helper requires `/usr/bin/python3` (Python 3.9 or later); pinned pure-Python dependencies and their licenses ship inside its executable zip. Systems without that interpreter must install it before using embedded PDF annotation. The PDFKit renderer is a universal binary. The Windows bundle needs no system Python. The first diagnostics request checks that the renderer can load. Linux uses Poppler for page import and reading.

Independent notebooks are local documents. The course-folder exchange protocol does not yet publish their directory; synchronizing lecture canvases does not imply that independent notebooks are synchronized.

## Plan

Reuse the vector editor, rooted library boundary and existing settings for independent documents. Keep the native PDF working-copy model behind one Flutter adapter, retain upstream plugin rendering, and package desktop dependencies through the release build. Record independent identity and PDF storage alternatives in [ADR 0038](../decisions/0038-independent-canvas-documents.md) and [ADR 0039](../decisions/0039-docked-pdf-working-copy.md).

## Verification

Use authenticated server tests for independent identity, traversal rejection, stale revisions and lecture compatibility; model and widget tests for transforms, Markdown, selection, pointer isolation and PDF distant seeks; Go race tests for persistence; native helper tests for source preservation, other-reader annotations, rotated margin coordinates, reread and revision conflicts. Check the macOS helper package and Android compile path separately from Flutter widgets. Run the Windows package probe and the study, render and info commands against a synthetic PDF under a path with Unicode and spaces before including the helper in the installer. No live account or private course material belongs in a test fixture.

## Evidence

[Notebook and canvas routes](../../daemon/internal/server/study_canvas_test.go), [rotation persistence](../../daemon/internal/library/study_selection_test.go), [notebook widgets](../../app/test/notebook_canvas_test.dart), [PDF gestures and bounded seeks](../../app/test/pdf_dock_test.dart) and [selection transforms](../../app/test/study_selection_geometry_test.dart) exercise these contracts. The [render-storm postmortem](../postmortems/0010-long-pdf-seek-render-storm.md) records the escaped Android memory failure. [Native PDF helper checks](../../scripts/desktop/test_pdf_notes.py) cover the packaged entry, revision conflicts, rotated margin geometry and preservation of other-reader annotations. The [PDFium tests](../../scripts/desktop/test_pdf_windows.py) cover dense page text extraction and provide the packaged helper smoke test.
