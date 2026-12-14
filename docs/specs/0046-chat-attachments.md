# Chat attachment lifecycle

Artifact-Version: 1
Status: Implemented
Review: User-specified contract pending upstream review.

## Intent

Paste into a conversation, preview a document and decide whether to keep it as learning material.

## Contract

A chat reference includes source, SHA-256, name and length. Data lives under `agent/attachments/blobs/aa/<digest>` in the data directory. Canvas references add an owner and resolve inside its study assets. Library references retain the original owner and a content-derived material ID. Renaming a file in that root preserves resolution. Replacing its contents invalidates the reference.

Only blobs up to 20 MiB travel. Draft references and the local orphan clock stay private. After a clean exchange, scan complete session logs including inactive branches and drafts. Start a seven-day grace period on first absence. An incomplete read defers deletion. Collection never walks the library. A disconnected peer can still have unpublished changes. Publish important work before deleting its chat.

## Plan

Share a paste and drop target, file picker, upload tray and read-only image, PDF and Markdown readers. Route explicit promotions through the folder uploader or the canvas importer. Open editors insert through the document undo stack. A closed canvas is revision checked.

## Verification

Check two-root sync, retry after late arrival, duplicate promotion, deletion, grace timing, branch persistence and unsupported model errors. PDF questions are limited to 32 pages and the request text budget. Scanned pages require image input. Unsupported formats remain available for saving.

## Evidence

[Exchange](../../daemon/internal/server/attachments_test.go), [collection](../../daemon/internal/datasync/attachments_test.go), [provider context](../../agent/src/attachments.test.mjs), [preview](../../app/test/attachment_preview_test.dart).
