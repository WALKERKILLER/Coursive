# Keep canvas previews separate from committed revisions

## Status

Accepted
Class: architecture

## Context and Problem Statement

A finger can reach the paper before the pen. A second contact can take ownership while a reader is scrolling or a group is moving. Recovery and remote saves can observe the document during these transitions.

## Decision Drivers

Cancellation must restore the starting state. A completed gesture must preserve stacking order, attached ink and the relative order of local undo entries and external receipts. Document readers and the daemon must receive a consistent revision with the existing wire format.

## Considered Options

- Edit the document at input frequency and restore a whole document snapshot on cancellation.
- Clone the document into an independent editing tree.
- Keep provisional state with the gesture and commit the affected records together.

## Decision Outcome

The [arbiter](../../app/lib/features/study_canvas/scope/canvas_pointer_contacts.dart) owns contact transitions and the rollback origin. The last finger lifting ends the touch sequence. A pen taking over sooner cancels the whole sequence, including reader scroll, camera, selection and geometry. An elapsed-time cutoff would let those previews commit at different times. A [transform session](../../app/lib/features/study_canvas/model/study_transform.dart) projects the selected records and connected endpoints from the original geometry. The renderer applies its matrix to contiguous runs in paint order. The document owns indexes and history. Geometry, appended ink and link edits record only the affected entries.

Partial erasure can cut a fragment made earlier in the same gesture. An ordered replacement journal lets the next cut query the live index. Cancellation reverses the journal. A save made during the gesture projects the committed ink by reversing those replacements on a private list. Mixed layer and content edits retain a full checkpoint because they replace several kinds of records and can change their order. External undo receipts keep their existing execution and ordering rules.

The save queue detaches mutable data at one revision and packs ink samples for transfer. Background encoding uses the same field projection as ordinary document export. An acknowledgement advances only the captured edit of the document that initiated the write.

## Pros and Cons of the Options

Live edits make preview simple but require the renderer, recovery and sync to agree on which mutations are provisional. A separate document tree duplicates indexing and can drift from the saved data. Gesture-local previews keep pointer updates small. They require explicit cancellation and retain selected objects during a drag. Snapshot preparation still scales with the document at save time.

## Links

- [Pen writing and card transforms](0040-pen-writing-and-uniform-card-transforms.md)
- [Reversible assistant actions](0106-reversible-local-assistant-actions.md)
- [Drag and cancellation](../../app/test/canvas_retained_drag_test.dart)
- [Erasure and rollback](../../app/test/canvas_erase_transaction_test.dart)
- [Save ordering and recovery](../../app/test/canvas_background_save_test.dart)
