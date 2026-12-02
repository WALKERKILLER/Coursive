part of 'study_document.dart';

extension StudyGroupGeometry on StudyDocument {
  Iterable<StudyCard> get cardPaintOrder sync* {
    yield* cards.where((card) => card.groupFrame);
    yield* cards.where((card) => !card.groupFrame);
  }

  StudyCard? cardAt(Offset point) {
    StudyCard? header;
    for (final card in cards.reversed) {
      if (!card.onCanvas || !visible(card.layer) || !card.containsWorld(point)) {
        continue;
      }
      if (!card.groupFrame) return card;
      final local = card.contentPoint(point) - card.contentRect.topLeft;
      if (local.dy <= 36 * card.contentScale) header ??= card;
    }
    return header;
  }

  Iterable<StudyCard> groupCards(StudyCard frame) => cards.where(
    (c) =>
        c != frame &&
        c.onCanvas &&
        c.layer == frame.layer &&
        frame.visualBounds.overlaps(c.visualBounds) &&
        c.corners.every(
          (point) => frame.rect
              .inflate(1e-7)
              .contains(frame.mapWorld(point, -frame.rotation)),
        ),
  );

  ({Set<String> cards, Set<String> ink}) groupSelection(
    Set<String> selected,
    Set<String> ink,
  ) {
    final groups = cards.where((c) => c.groupFrame && selected.contains(c.id));
    if (groups.isEmpty) return (cards: selected, ink: ink);
    final members = {...selected}, strokes = {...ink};
    for (final group in groups) {
      members.addAll(groupCards(group).map((c) => c.id));
      for (final stroke in inkIn(group.visualBounds)) {
        if (stroke.layer != group.layer || stroke.anchor.isNotEmpty) continue;
        final inside = group.rect.deflate(stroke.width / 2);
        if (stroke.points.every(
          (p) => inside.contains(group.mapWorld(p.p, -group.rotation)),
        )) {
          strokes.add(stroke.id);
        }
      }
    }
    return (cards: members, ink: strokes);
  }
}
