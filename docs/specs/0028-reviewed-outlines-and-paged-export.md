# Reviewed outlines and paged study-note export

Artifact-Version: 1
Status: Approved
Approved-By: maintainer (WALKERKILLER) through the settled decisions of [epic 18](https://github.com/WALKERKILLER/Coursive/issues/18) and sub-issues 23–25, with the explicit request to implement them on 2026-11-07; the pull request review confirms this record.

## Intent

Turn the material a learner selected on the canvas into a review outline that the learner, not the model, decides on. The assistant proposes a draft with cited facts, its own summaries, review questions and the marks it could not interpret; the learner reviews every item, saves the result as an ordinary lecture note and may export it as Markdown or a paged PDF whose citations stay readable on paper.

This extends [0027](0027-grounded-canvas-answers.md): evidence IDs, the read-only tool boundary, budgets and explicit pins are unchanged. Non-goals: the model writing notes, cards or files; automatic interpretation of ticks, arrows or circles; rebinding stale evidence to new material; cloud export services; the tutor mode of issue 27.

## Contract

### Proposal (`task: "propose_outline"`)

- A run started with `task: "propose_outline"` reads only the bound sources, ignores earlier turns of the conversation and returns `outline_proposal` beside the normal answer, evidence and trace. Outline turns are not replayed as history to later answers. Unknown tasks are rejected.
- `OutlineProposal` version 1: `proposal_id`, lecture, conversation and turn IDs, `source_revision`, `source_fingerprints`, `state` (`draft`, or `accepted` with `note_id` and `note_hash`), `title`, at most 50 `sections` (`heading`, `level` 1–3, at most 20 `items`), at most 20 `conflicts` with evidence on both sides, at most 20 `unresolved_questions` and at most 24 `missing_sources`.
- An item has `kind` `fact` (must cite issued evidence), `summary`, `question` or `unresolved_mark`, its `text`, at most 24 `evidence_ids` and a `review` of `pending`, `confirmed`, `to_check` or `needs_interpretation`. A mark carries the ink or image `source_id` and anchor it came from and a learner `choice` (`mastered`, `key`, `review`, `custom` with `choice_text`, `keep`); until chosen it is `needs_interpretation`. Selected ink the run never saw becomes such a mark instead of a guess.
- The host keeps only issued evidence (at most 120 per outline), clips text, maps unknown kinds to `summary` and trims the draft to the 300 KB result budget. A reply that is not an outline is an error with no draft. The daemon validates all of this when the conversation is saved.

### Reading a saved outline

New handouts and outlines from the canvas arrive in the pending draft tray. A saved version 1 outline opens on demand from its conversation in the full-window Markdown reader. The reader displays the learner's saved choices, unresolved marks, conflicts, and source status. It supports contents, search, and return to the canvas at its original position. Opening or closing it leaves the proposal and its handwritten sources intact.

### Saving as a note or a draft card

Saving a note uses the stable ID `outline-<proposal_id>`. A new note is written with `create_only`. A retry that finds the same body reuses the note. An existing note with a different body is preserved and the reader offers a separate copy. After the note exists, the conversation records the note ID, body hash and accepted state.

The reader can submit the Markdown to the existing canvas draft endpoint. The request includes the current revision, a stable destination card ID and the verified evidence still available to this operation. The canvas receives the card when the learner accepts the draft.

### Export

- The note body holds the pending and confirmed items, with 问题 and 未核实 tags, and the marks the learner chose. Everything unconfirmed (conflicts, uninterpreted or kept marks, 待查 items, open questions and unread sources) goes to a 「待核实」 appendix under a note that it is not a conclusion. Sources are a numbered list with a readable label, page or time, quote, 「依据已失效」 where it applies and a `coursive://` link back.
- Markdown is the note body. The PDF is built on the device from the same document (A4 or Letter, portrait or landscape, normal or compact margins). It has a text layer, a contents page with real page numbers when there are four or more headings, linked citation marks, footers with page numbers, no heading stranded at the bottom of a page, code split rather than dropped, and rendered math and ink.
- The preview renders the exact bytes that will be saved, through `POST /api/export/pdf-preview` (the PDF body, at most 40 MB; `page`); it writes nothing. Missing glyphs are listed before saving. A save failure keeps the note and offers Markdown. Exporting changes no source, note or canvas data.

## Plan

Host outline task and assembly; daemon proposal validation and the preview route (app-only, the assistant host does not call it); app archive reader, note save and PDF builder with a subset Noto Sans SC. A shared fixture `daemon/internal/library/testdata/outline-turn-result.json` is written by the host test and read by Go and Flutter.

## Verification

Go validates good, resolved and accepted proposals and rejects malformed ones, saves notes idempotently with conflicts, and renders preview bytes without keeping files. Node covers issued-only evidence, unread ink, the size budget with 40 passages and 15 marks, scope and history isolation, malformed replies and the shared fixture. Flutter covers archived marks and stale evidence, note save and conflict, a lost draft receipt, close and Esc, Markdown output and a Poppler-checked PDF.

## Evidence

- Go: [study_conversation_test.go](../../daemon/internal/library/study_conversation_test.go) (`TestStudyConversationValidatesOutlineProposals`), [outline_note_test.go](../../daemon/internal/library/outline_note_test.go), [pdf_preview_test.go](../../daemon/internal/library/pdf_preview_test.go).
- Node: [canvas-agent.test.mjs](../../agent/src/canvas-agent.test.mjs) (outline tests and the shared fixture).
- Flutter: [study_outline_archive_test.dart](../../app/test/study_outline_archive_test.dart) and [outline_export_test.dart](../../app/test/outline_export_test.dart), which checks a seven-section A4 outline with Chinese, math and code through Poppler: text layer, contents pages matching headings, no stranded headings, footer page numbers and different bytes for Letter.
- Not observed yet: outline quality with a real model, an Android tablet, an external PDF reader opened from the file manager, screen readers and Windows or macOS saves.
