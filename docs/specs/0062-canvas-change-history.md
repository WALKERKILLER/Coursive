# Canvas change history

Artifact-Version: 1
Status: Implemented
Approved-By: maintainer, explicit approval of 2026-12-30

## Intent

A learner writes while the assistant changes the same canvas. Three things are missing: undo that respects a stroke just finished, a way to get a deleted card back later, and a way to reproduce a canvas problem without the app.

Most of the record already exists. The [canvas files](0038-local-canvas-files.md) keep every change as a content-addressed node with its parents and never remove one. An assistant batch is a draft with a before-state for each edit, applied or rejected as a whole; undoing it leaves alone anything edited since. This contract extends those two records. It does not add an operation log, which would be a second source for the same facts.

Non-goals: a timeline interface, undoing another device's local steps, and removing old history.

## Contract

**Undo order.** The canvas keeps one undo button and one order by time. One assistant batch is one step. There is one exception: when the newest step is an assistant batch and the learner finished a stroke within the 3 seconds before that batch arrived, undo first removes that stroke. The next undo removes the batch. Removing the stroke leaves the batch unchanged, and undoing the batch leaves ink written after it unchanged. Redo reverses the steps in the order they were undone.

**Batches.** Undoing a batch writes a new revision; it never returns the document to an older one. A card changed since the batch stays, and the receipt names it in `retained`. An invalid field in any operation rejects the whole batch and writes nothing. Automatic mode applies a reversible batch at once. Asking mode shows a card. Removing cards, widgets and skill output always show a card, as in [0061](0061-capability-gateway.md).

**Refresh.** Applying or undoing a batch reloads only the cards, connections and strokes that differ. The viewport, selection, open editors and a stroke in progress do not change. If an affected card is being edited, the edit stays on screen and the card reads as changed elsewhere.

**Deleted cards.** `GET /api/canvases/{id}/deleted` lists cards that a revision of the last 30 days contained and the current document does not, newest first, 50 per page: card ID, type, title, time, and the revision that still contains it. `POST /api/canvases/{id}/deleted/{card}/restore` takes that revision and a request ID. It adds the card with its attached ink, and with those connections whose other end still exists, as a new revision and one undo step. If the card ID is in use again it returns 409. If the card's layer is gone, the card goes to the active layer. A missing material leaves the card in place with its usual missing state.

Deleted cards come from the history that already syncs with the canvas. There is no separate bin, so nothing is copied and nothing expires. The 30 days limit the list, not the data. The interface must not say that a deleted card is erased.

**Replay.** `coursive-daemon canvas-files verify BOARD_DIR` works offline and changes nothing. It reads every change in parent order, checks each part against its hash, rebuilds the document at each step and prints JSON: number of changes, heads, whether the final document equals the current one, and the first change that fails with its reason. The exit code is 0 only when every change is valid. The output contains IDs, counts and reasons, never card text, titles, ink or file paths. The existing `heads` and `export` do not change.

**Access.** The routes are for the learner interface. External clients and the assistant receive neither; a later capability needs its own classification.

## Plan

1. `verify` in the canvas files package and command.
2. The stroke exception in the document's undo order, by stroke ID.
3. The two routes, their API contract and both clients, then the list in the canvas menu.
4. Partial refresh after a batch.

Each step is one pull request. Steps do not depend on each other.

## Verification

- Write, let a batch arrive within 3 seconds, then undo twice: the stroke goes first, the batch second. Repeat at 4 seconds: the batch goes first.
- Apply a batch, write on and edit one of its cards, then undo the batch: the new ink and the edited card stay and `retained` names the card.
- Put one invalid field in a batch of 20: no revision is written.
- Delete a card with ink and two connections, one to a card deleted later. Restore it: the ink and one connection return, and one undo removes them again. Repeat the request ID: one card exists.
- Run `verify` on a canvas with concurrent edits from two devices, on one with a damaged part and on one with a missing parent. Only the first exits with 0. No output contains text from the canvas.
- Record that a batch of 20 cards on a canvas of 500 rebuilds only the changed cards and does not interrupt a stroke.

## Evidence

The [selection tests](../../app/test/canvas_batch_refresh_test.dart) retract an older batch from a single card after two strokes and finish a third stroke while the request is in flight. They check the saved samples and stroke-by-stroke undo. A stroke begun on a retiring card keeps its writing surface through the next save.

Refresh is implemented: [batches shown in the open canvas](../../app/test/canvas_batch_refresh_test.dart) covers unsaved ink, a stroke in progress, an open editor, undo and 20 of 500 cards. Undo order is implemented: [stroke before batch](../../app/test/canvas_undo_order_test.dart), and in the open canvas in the refresh tests. A batch the learner accepts by hand is undone before the stroke, because accepting it was the latest action. Replay is implemented: [verification tests](../../daemon/internal/canvasfiles/verify_test.go) cover concurrent edits, a damaged part, a missing parent and output without canvas text. What already holds: [batch undo and whole-batch rejection](../../daemon/internal/library/desk_drafts_test.go) and [the change files](../../daemon/internal/canvasfiles/store_test.go).

Deleted cards are implemented: [list and restore](../../daemon/internal/library/deleted_cards_test.go) and [the canvas menu entry](../../app/test/canvas_deleted_cards_test.dart). The list also carries the first line of each card's text, because most text cards share one title.
