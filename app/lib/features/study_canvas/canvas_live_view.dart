import 'dart:ui';

import 'scope/canvas_ports.dart';
import 'model/study_document.dart';

/// What the canvas shows, for [ScreenContext.attachCanvas]: identities and
/// positions only, never text or strokes.
Map<String, Object?> liveCanvasView(CanvasScope scope) {
  final d = scope.document;
  if (d == null) return const {};
  final reading = scope.reader.focusedMaterial;
  final cards = [
    for (final c in d.cards)
      if (scope.edits.selection.contains(c.id)) c,
  ];
  final paper = _paperInFront(d, reading, cards, scope.viewport.visibleWorld);
  return {
    if (cards.isNotEmpty) 'selected_cards': [for (final c in cards.take(64)) c.id],
    if (scope.edits.detail.strokeIds.isNotEmpty) 'selected_strokes': scope.edits.detail.strokeIds.length,
    if (paper != null) 'document': {'card_id': paper.id, 'page': paper.page < 1 ? 1 : paper.page},
    ...?scope.repository.externalViewport,
  };
}

/// "This page" means the open reader, then the selected paper, then the one
/// under the middle of the view.
StudyCard? _paperInFront(DocumentModel d, StudyCard? reading, List<StudyCard> selected, Rect view) {
  bool paged(StudyCard c) => c.pageCount > 0 || c.type == 'pdfdoc';
  if (reading != null && paged(reading)) return reading;
  final chosen = selected.where(paged).toList();
  if (chosen.length == 1) return chosen.single;
  if (chosen.isNotEmpty || view.isEmpty || !view.isFinite) return null;
  return d.cards.where((c) => paged(c) && d.visible(c.layer) && c.rect.contains(view.center)).lastOrNull;
}

/// The learner's pen, finger or text editor comes before an assistant.
bool canvasInUse(CanvasScope scope) =>
    scope.input.contacts.active || scope.input.drawingPointer != null || scope.edits.textCard != null;
