# Canonical canvas documents and recording cards

Artifact-Version: 1
Status: Approved
Approved-By: local deployment owner, explicit product decision on 2026-12-03

## Intent

Give material from the course library and files placed from disk one recording surface. Retire the old canvas readers and the duplicate document routes. The course library remains the source of recordings, courseware, assignments and transcripts.

## Contract

A recording uses the same controls on its poster and during playback. Course subtitles and bookmarks belong to the linked lecture. A poster holds no native decoder. Starting a second recording releases the previous decoder, including when moving between the board and a reader.

Canvas documents use markdown, PDF document, video, image, group, file and aside cards. Plugin objects and live cards retain their existing permission and rendering boundaries. Strokes retain their world points, pressure and anchors. The existing canvas folder, pages, reader, lasso, connections and pending-draft approval rules apply to these documents.

A Markdown card with a `note_id` reads its body from that note within the canvas’s course scope. Saving an edit checks the same note ID and the last-read body. The board stores the reference only. Forks and offline bundles snapshot the authorized body.

All canvas operations address the canvas ID. The library skips an unrecognized document or returns an explicit unavailable state for that document. Discovery and failed opens preserve the original bytes. A fresh document must be distinguishable from an old one before writing. Other canvases, ordinary course files and lesson metadata remain accessible when an old canvas is present. Historical parts are never replayed.

A PDF import retains its original file and renders the first page. An extracted page uses the same `pdf` card type with `page_only` and a one-based page number. A column arranges cards on one board. Fixed pages keep their page number when detached or forked, including when resolving quoted text.

Practice takes place in Markdown or assistant chat. Existing quiz records remain available to plugins and the activity report.

Opening chat history reads the sidebar conversation file on demand. Placing an aside creates a geometric card with a conversation ID. Pinning an answer creates a Markdown card with its sources. A fork of an aside snapshots the discussion as Markdown.

## Plan

Unify the recording surface and focus routes, then retire historical card renderers. Change the document boundary and both clients together. Run the release checks before updating the installed Mac application.

## Verification

Use temporary libraries with current and retired documents beside original course files. Check discovery, open, save, restart and original file hashes. Exercise both clients against the same route fixtures. Verify poster actions, playback handoff, focus navigation, ink, material folders and plugin cards through their normal entry points.

## Evidence

Pending implementation.
