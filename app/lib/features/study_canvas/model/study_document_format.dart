import 'dart:math' as math;

import 'study_card.dart';

const currentCanvasFormat = 10, anchorFormat = 9, positionLockFormat = 8;

bool hasAnchorData(StudyCard card) =>
    card.anchorLinks.isNotEmpty || card.termScope.isNotEmpty || card.termSlug.isNotEmpty;

/// The oldest format that can hold a canvas, so older apps keep opening it.
/// [floor] is the format it already had.
int writtenFormat({
  required int floor,
  required List<StudyCard> cards,
  required bool plugins,
  required bool surfaceInk,
  required bool linkAnchors,
}) {
  if (surfaceInk || cards.any((c) => c.paperWidth != 760 || c.readingMarks.isNotEmpty) || linkAnchors) {
    return currentCanvasFormat;
  }
  var version = math.max(floor, plugins ? 5 : 3);
  if (version >= anchorFormat) return version;
  // A later card may need anchors even after a geometry lock raised the floor.
  for (final card in cards) {
    if (hasAnchorData(card)) return anchorFormat;
    if (card.positionLocked) version = positionLockFormat;
    if (version >= positionLockFormat) continue;
    if (card.contentScale != 1) version = 7;
    // Once rotation is supported, only scaling or a lock can raise the floor.
    if (version >= 6) continue;
    if (card.rotation != 0) {
      version = 6;
    } else if (card.quarterTurns != 0) {
      version = math.max(version, card.type == 'image' ? 4 : 6);
    }
  }
  return version;
}

// Rect width and height subtract two world coordinates. A rotation at a
// limit can turn 24 into 23.99999999999997. Keep larger errors observable.
Map<String, dynamic> cardRow(StudyCard card) {
  final row = card.json();
  for (final key in const ['w', 'h']) {
    final size = row[key] as double;
    if (size < 24 && size >= 24 - 1e-7) row[key] = 24.0;
    if (size > 100000 && size <= 100000 + 1e-7) row[key] = 100000.0;
  }
  return row;
}
