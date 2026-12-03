# Canonical canvas documents and recording cards

Artifact-Version: 1
Status: Approved
Approved-By: local deployment owner, explicit product decision on 2026-12-03

## Intent

Give material from the course library and files placed from disk one recording surface. Retire the old canvas readers and the duplicate document routes. The course library remains the source of recordings, courseware, assignments and transcripts.

## Contract

A recording uses the same controls on its poster and during playback. Course subtitles and bookmarks belong to the linked lecture. A poster holds no native decoder. Its fullscreen action opens the same fullscreen player at the displayed position, paused. Opening the dedicated card reader remains a separate action. Leaving fullscreen restores a changed window mode and keeps a window that was already fullscreen. Starting a second recording releases the previous decoder, including when moving between the board and a reader.

The stored document, HTTP document and offline bundle document all use integer format version 10. Opening or saving requires that version. An unsupported bundle leaves the destination library intact. A document GET for an unsupported stored version returns HTTP 422. Opening a lecture recording or timestamp can still show the original recording at the requested position and retry the canvas read. Ordinary canvas opens report the document error.

Attaching a lecture with recorded playback or an indexed video asset creates a video card. A lecture without either remains a Markdown reference. A reviewed video window can use the mounted lecture transcript when its card represents the course stream or plays the exact indexed original. A canvas-local file uses its own clip transcript. Context reads a recording only when its visible card is in `objects`. Playback positions (`object_video_ms`) and clip windows (`video_ranges`) use that card’s ID, including for the default lecture recording. Each copy has its own window and counts once toward the 24-source budget. Context requests with retired global recording fields or timing keys for unselected or non-video cards return HTTP 400.

When reading a previously saved conversation, a global recording window can carry over only when the live binding explicitly selected the visible primary card for that lecture. An ambiguous course recording binding is omitted. Archived answers and their issued source IDs retain their original meaning.

The material picker reads `GET /api/canvases/{id}/material` for the active page. The returned originals and `POST` placement use the same mounted courses. An unbound canvas has an empty material list.

Canvas documents use markdown, PDF document, video, image, group, file and aside cards. Plugin objects and live cards retain their existing permission and rendering boundaries. Strokes retain their world points, pressure and anchors. The existing canvas folder, pages, reader, lasso, connections and pending-draft approval rules apply to these documents.

A Markdown card with a `note_id` reads its body from that note within the canvas’s course scope. Saving an edit checks the same note ID and the last-read body. The board stores the reference only. Forks and offline bundles snapshot the authorized body.

All canvas operations take the ID returned by discovery or creation, including its `nb:` or `lec:` prefix. Passing only a notebook directory name returns HTTP 400, including for recording bytes and clip task creation, polling and cancellation. Cancelling a running clip stops the task. Cancelling a finished task returns its terminal state and result. The library skips an unrecognized document or returns an explicit unavailable state for that document. Discovery and failed opens preserve the original bytes. A fresh document must be distinguishable from an old one before writing. Other canvases, ordinary course files and lesson metadata remain accessible when an old canvas is present. A notebook containing only split history is excluded from discovery. A current-format document beside that history remains readable. Notebook deletion preserves the archived directory.

The daemon derives a course home notebook ID from the course ID and document format. All devices opening the same course in this format use the same home. Its materials stay in the physical course folder. Discovery and review selection skip retired boards and pages. A hidden bound page still prevents deleting its parent.

A PDF import retains its original file and renders the first page. An extracted page uses the same `pdf` card type with `page_only` and a one-based page number. A column arranges cards on one board. Fixed pages keep their page number when detached or forked, including when resolving quoted text.

Practice takes place in Markdown or assistant chat. Existing quiz records remain available to plugins and the activity report.

Opening chat history reads the sidebar conversation file on demand. Placing an aside creates a geometric card with a conversation ID. Pinning an answer creates a Markdown card with its sources. A fork of an aside snapshots the discussion as Markdown.

Both chat entrances send the current `canvas_id`. On-canvas source anchors and selection context use that canonical ID in `workspace_id`. The assistant checks the returned scope before contacting a model. A lecture canvas can read its lesson memory. Notebook questions use their reviewed canvas context. Selection context exposes readable sources and object IDs. The run returns its answer and evidence. A proposed edit returns the ID of a pending draft on the receiving canvas.

Before retrying a conflicting lecture edit, the app records the fetched board through `POST /api/canvases/{id}/recovery-copy`. The daemon keeps the exact request bytes in the owning canvas’s recovery directory. A retry reuses an identical copy.

Stored drafts must identify their owning canvas and match their filename. Unsupported drafts remain on disk and cannot be accepted.

## Plan

Unify the recording surface and focus routes, then retire historical card renderers. Change the document boundary and both clients together. Run the release checks before updating the installed Mac application.

## Verification

Use temporary libraries with current and retired documents beside original course files. Check discovery, open, save, restart and original file hashes. Exercise both clients against the same route fixtures. Verify poster actions, playback handoff, focus navigation, ink, material folders and plugin cards through their normal entry points.

## Evidence

The [notebook isolation test](../../daemon/internal/library/canvas_unified_test.go) checks that discovery skips a split-only notebook, a neighboring canvas opens, and archived files survive a deletion request. The [draft tests](../../daemon/internal/library/study_drafts_test.go) exercise current, unscoped and foreign draft files. The [authenticated fixture](../../daemon/internal/server/canvas_library_fixture_test.go) reads and saves a materialized board with pressure-sensitive ink, a course recording and a referenced note.
