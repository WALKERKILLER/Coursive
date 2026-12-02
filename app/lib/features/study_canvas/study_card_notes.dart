import '../../core/api.dart';
import 'study_document.dart';

/// Synchronizes the display copy of a linked note. The daemon owns the body.
class StudyCardNotes {
  StudyCardNotes(this.api, this.canvas, this.isCurrent, this.install);

  final Api api;
  final String canvas;
  final bool Function(StudyDocument) isCurrent;
  final void Function(StudyCard, String) install;
  final _reads = Expando<Object>();

  bool _attached(StudyDocument doc, StudyCard card, String reference) =>
      isCurrent(doc) &&
      card.externalNote &&
      card.documentId == reference &&
      doc.cards.contains(card);

  Future<void> refresh(StudyDocument doc, {String? noteId}) async {
    final cards = doc.cards
        .where(
          (card) =>
              card.externalNote &&
              (noteId == null || card.documentId == noteId),
        )
        .toList();
    for (final card in cards) {
      if (!isCurrent(doc)) return;
      try {
        await _load(doc, card, editing: false);
      } catch (_) {
        // A failed background refresh leaves the last displayed body in place.
      }
    }
  }

  Future<bool> openEditor(StudyDocument doc, StudyCard card) =>
      _load(doc, card, editing: true);

  Future<bool> _load(
    StudyDocument doc,
    StudyCard card, {
    required bool editing,
  }) async {
    final read = Object(), reference = card.documentId, previous = card.text;
    if (!_attached(doc, card, reference)) return false;
    _reads[card] = read;
    String body;
    try {
      final note = await api.readCanvasCardNote(canvas, card.id);
      if (note['id'] != reference || note['body'] is! String) return false;
      body = note['body'] as String;
    } on ApiError catch (e) {
      if (e.status != 404 || editing) rethrow;
      // Historical lesson cards store a readable copy inside the canvas.
      if (card.lessonNote) return false;
      body = '';
    }
    if (_reads[card] != read ||
        !_attached(doc, card, reference) ||
        card.text != previous) {
      return false;
    }
    if (body != previous) install(card, body);
    return true;
  }

  Future<bool> save(
    StudyDocument doc,
    StudyCard card,
    String reference,
    String base,
    String body,
  ) async {
    if (!_attached(doc, card, reference) || card.text != base) return false;
    final note = await api.saveCanvasCardNote(
      canvas,
      card.id,
      reference,
      base,
      body,
    );
    if (!_attached(doc, card, reference) ||
        note['id'] != reference ||
        note['body'] is! String) {
      return false;
    }
    _reads[card] = null;
    if (card.text != base && card.text != body) {
      // A sync notification delivered another body during the save.
      return openEditor(doc, card);
    }
    if (card.text != note['body']) install(card, note['body'] as String);
    return true;
  }
}
