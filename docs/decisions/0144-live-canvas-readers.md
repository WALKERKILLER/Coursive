# Keep live canvas readers across camera movement

## Status

Accepted
Class: architecture

## Context and Problem Statement

A student moves from a chapter to a diagram, scrolls a page and writes on it. A captured card face has no interactive controls of its own. Replacing that face on the first touch can lose a tap or a scroll delta. Capturing, resizing and evicting images during a pinch can also compete with the gesture for time.

## Decision Drivers

Keep the same text, controls, scroll position and accessibility tree through a camera gesture. Bound the work of opening a large document. Preserve paper coordinates and the ordering of ink, cards and links.

## Considered Options

- Cache rendered images of distant cards and restore their controls as needed.
- Keep all readers mounted regardless of document size.
- Retain a working set of live readers and let their paint layer reuse idle captures.

## Decision Outcome

This decision refines the working set in [0143](0143-retained-canvas-projections.md). A lesson with fewer than 32 cards fixes the stage to the union of its cards and the initial viewport buffer. The first frame mounts readers within 48 logical pixels of the viewport, sections and readers needed for editing, playback or export. Other cards show a decoded face or a paper outline and title strip until their readers mount. Each idle frame adds at most one reader, prioritizing the current viewport and then nearer cards. Contacts, drawing and camera motion suspend this work. Once mounted, readers stay mounted through camera movement. Larger documents use a buffered spatial query with explicit retention for active content. While the camera sweeps, an incoming edge of readers mounts over several layouts, nearest first, and always before a reader becomes visible. The camera transforms the world. Each card keeps its own controls, layout, focus, semantics and scroll position.

On Android, iOS and macOS, an idle queue captures one eligible face at a time. Within the 96 MiB budget, visible readers take priority. A refresh reserves room for both images and can evict distant offscreen faces. It keeps the previous image until the replacement passes the attachment, content, size and input checks. A cancelled refresh releases only the candidate image. Editing, resizing, scrolling or changing ink still invalidates the affected face. Missing or stale images fall back to live painting.

A lesson looks up its visible faces first. The [device cache](../../app/lib/features/study_canvas/scope/card_raster_boundary.dart) uses only `getTemporaryDirectory()/coursive-card-rasters/`. A missing temporary directory disables persistence. Workspace data, exports and sync never include these files. SHA-256 covers the renderer version, notebook, appearance, resolution, card fields, scroll position and anchored strokes with layer visibility. A decoded PNG counts against the same memory budget as a fresh capture. Changes to the document or card can cancel a pending read.

After input settles, one idle encoder at a time writes a temporary PNG and renames it into place. Successful reads refresh modification times at idle. Before each write the cache evicts the oldest files to fit the incoming bytes within 128 MiB, including temporary storage. A corrupt or oversized entry is a miss. The [cache tests](../../app/test/card_raster_cache_test.dart) exercise storage isolation, invalidation and eviction. The [reader tests](../../app/test/card_raster_boundary_test.dart) cover first-frame residency, suspension and recovery.

The first camera frame switches eligible readers to their retained images. After 240 ms of rest the queue checks for contacts, drawing, pinching, camera animation and snapshots before resuming. At reading scale the visible faces then return to vector painting. Static link layers follow the world transform and update stroke widths at the settled scale. Moving endpoints and edits still invalidate their own layers. Touch and trackpad pinches both suppress control hits until the gesture ends.

Android requests the fastest supported display mode at the current physical resolution when the activity resumes or regains focus. The system determines the actual presentation rate. On Android and iOS, GlassBackdropScope permits backdrop sampling for an overlay or for browsing an empty, sparse notebook outside writing and pinch gestures. This keeps moving paper out of the drawer's backdrop filter. [Spec 0054](../specs/0054-intelligent-ui-fabric-surfaces.md) defines the Fabric frame and clip for each surface.

The live ink tail composites with source-over to avoid sampling the paper on every pointer update. Committed highlighters on light paper use darken in the retained ink layer to preserve dark text and ink. Dark paper keeps source-over. The [pixel tests](../../app/test/canvas_ink_pixels_test.dart) cover the difference between preview and commit.

Markdown readers can defer offscreen layout when selection and passage anchors allow it. Widget cards start live content on demand. Ink and connection invalidation, page transforms and gesture ownership remain independent of card residency.

## Pros and Cons of the Options

Replacing readers with images would require a second path for the first tap and accessibility. Keeping every reader mounted makes opening a large board depend on its entire contents. A bounded working set limits that cost, although crossing its margin still requires layout. Reusing a rendered face trades memory and idle capture work for less raster work during motion. The first gesture on a cold board may still need live painting.

## Links

[Gesture contract](../specs/0034-canvas-gesture-and-uniform-scale.md), [viewport policy](../../app/lib/features/study_canvas/ink/study_viewport_culling.dart), [reader retention](../../app/test/canvas_interaction_budget_test.dart), [first header tap](../../app/test/canvas_projection_action_test.dart) and [passage navigation](../../app/test/canvas_markdown_window_test.dart).
