# Canvas gestures, uniform scale and selection questions

Artifact-Version: 1
Status: Approved
Approved-By: local deployment owner, explicit implementation request on 2026-11-15

## Intent

Use the pen for writing and fingers for navigation and object manipulation on macOS and Android. All built-in cards scale uniformly with their existing internal layout and attached ink. Extend the accepted [canvas/PDF contract](0033-canvas-documents-and-pdf-ink.md) without expanding assistant permissions or changing plugin objects.

## Contract

A selection has four corner grips and one rotation grip with at least 44 logical pixels of touch area independent of camera zoom. For one card, corner resizing independently adjusts width and height with the opposite corner fixed, including rotated cards. A group scales proportionally. Both operations transform attached world ink once. PDF-native ink stays in page coordinates. Card `content_scale` defaults to 1 for older documents; a non-unit value requires format 7. Older formats remain readable, and source PDFs are unchanged. Bounds remain finite and within the existing document limits.

When a lasso touches a single eligible card and selects no ink, the user sees its rotated card frame, with the same upper action bar, four side connection points and transform grips as a pointer selection. An area inside one PDF follows [0027](0027-grounded-canvas-answers.md#selection-and-asking) instead. Attached ink follows its card once. For ink or several objects, the lasso keeps a single contour and a fixed set of members. Dragging inside moves those members. Choosing resize or rotate replaces the contour with their shared transform frame. A selection of part of a material keeps its crop handles and source region.

Rotation uses an absolute angle for a single card and gesture-relative angle for a group, preserving relative orientation. Multiples of 45 degrees attract within 4 degrees and release after 7 degrees. A label, guide and one touch haptic communicate a snap. Snapping is on by default, and Alt or Option temporarily bypasses it. Rotation and scale preview from their starting geometry, create one undo entry only when changed, save after completion and revert on cancellation.

A selected whole card has a connection point at the middle of each side. Dragging a point previews a connection and snaps the preview to the destination edge before release. A valid drop adds an undoable relationship between the cards. The relationship stores both card IDs and the optional `from_edge` and `to_edge` fields together. Each edge names a local side of its card and follows that side when the card rotates. Existing connections without edges continue to route automatically. The canvas map includes both types of relationship. The optional edge fields `color` (unsigned ARGB), `direction` (`forward` by default, `both`, or `none`) and `show_label` (false by default) are preserved through storage and map reads. Endpoint IDs stay stable when the user changes the arrowheads. Editing a nonempty caption on the line makes it visible.

In selection mode, tapping a relationship opens its controls. Dragging the first or second half of the visible curve moves the corresponding endpoint. The other endpoint stays on its card and uses its existing port, or the nearest port to its visible attachment for an automatically routed connection. Releasing over an editable card snaps the moving end to that card and saves one undoable edit. Releasing over empty space or canceling keeps the original relationship. The caption, color and arrow direction stay with the relationship.

Controls and transform grips own their contacts before writing or navigation. Pen contact on a card title or in content writes or erases even when the card is selected; touchdown holds do not turn handwriting into a card drag. Finger title taps select and title drags move; finger content scrolls readers; blank drags pan. Two fingers navigate the camera even when they begin inside a reader. Second-finger takeover ends a valid single-finger transform and freezes reader scrolling at its current offset. Active pen writing rejects palm contacts outside controls; hover does not block navigation, and stale palm contacts remain blocked until lifted without delaying fresh gestures after pen-up. Mouse and trackpad navigation retain their shortcuts.

Opting in to an image attachment dismisses the keyboard to restore the selection viewport before capture. The captured attachment is immutable while composing. A PDF selection records its actual page and crop, so reading another page or resizing the screen cannot relabel or replace the attachment. Existing invalidated selections give a recoverable error without discarding the question. A failed model request terminates the busy state and permits retry. The canvas conversation and main assistant share a searchable, height-bounded, touch-scrollable model picker. Preference saves complete before a request starts; unavailable choices cannot silently route to a different provider.

### Model selection and sign-in

The authenticated local agent starts a single OpenAI browser sign-in with `POST /agent/openai-login`, returning an official authorization URL or a completed status. `GET /agent/openai-login` reports `idle`, `waiting`, `done` or `error`; `idle` after starting indicates the agent restarted. If the SDK cannot listen on port 1455 because it is occupied, the start request fails before returning a browser URL and polling reports `callback_busy`; exchange and authorization failures expose only their phase and a local error message. The SDK checks the callback state and handles the token exchange. The installation’s random UUID is stored in `oauth-device-id` in the private agent directory (mode 0600), outside course sync. Model writes are serialized. A chat or canvas request sends `model_choice` when the user explicitly chose one. A failed model change blocks sending until a model is successfully selected; other preference writes do not change this state.

## Plan

Share gesture ownership and card coordinate conversion, implement snapshot-based object transforms and retain native PDF caches. Extend Flutter, Go and Node document contracts together. Supersede the touchdown-hold decision in [ADR 0040](../decisions/0040-pen-writing-and-uniform-card-transforms.md). Use generic fixtures for screenshots and recordings.

## Verification

Exercise snap hysteresis and wraparound, rotated scaling, locked groups, old/new document round trips, cancellation/undo, real widget contacts from all pointer kinds, keyboard occlusion, page-bound screenshots, model-list finger scrolling, unavailable models and failed-run recovery. On both devices run writing, reading, selecting, scaling, rotating and writing again, then verify data preservation and cross-device scale/rotation. Record profile frame timing; previews must neither save on every move nor reparse a complete PDF on each frame.

## Evidence

Regression evidence is added with the owning geometry, document, input, PDF, selection-question and model-picker tests. The [sign-in integration test](../../agent/src/chatgpt-login.test.mjs) holds port 1455 and exercises both the installed model runtime and its bundled OAuth provider with a temporary device identity. Device acceptance records remain outside the repository and contain no public course content.
