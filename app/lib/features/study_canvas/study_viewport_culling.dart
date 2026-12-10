import 'dart:ui';

import 'study_document.dart';

const _richTextWeightLimit = 16000;

/// Short-circuit on string lengths so estimating typesetting work never parses Markdown.
bool studyDenseScene(StudyDocument document) {
  if (document.cards.length >= 32 || document.strokes.length >= 512) return true;
  var weight = 0;
  for (final card in document.cards) {
    if (card.collapsed || !document.visible(card.layer)) continue;
    if (card.markdownReader) {
      weight += card.text.length;
    } else if (card.generated) {
      for (final block in card.blocks) {
        weight += block.text.length;
        if (block.type == 'table') weight += 96 * block.rows.length;
        if (block.type == 'math') weight += 256;
        if (weight >= _richTextWeightLimit) return true;
      }
    }
    if (weight >= _richTextWeightLimit) return true;
  }
  return false;
}

/// The camera transforms the existing scene until the viewport approaches its
/// edge. A smaller inner margin triggers layout before new cards enter view.
class StudyViewportCulling {
  Rect _inner = Rect.zero;
  bool overview = false;
  Rect? capture;

  bool needsLayout(Rect view, double zoom) =>
      !_inner.contains(view.topLeft) ||
      !_inner.contains(view.bottomRight) ||
      overview != _overviewAt(zoom);

  bool _overviewAt(double zoom) => overview ? zoom < .36 : zoom < .30;

  Rect layout(Rect view, double zoom) {
    overview = _overviewAt(zoom);
    _inner = view.inflate(192 / zoom);
    return view.inflate(288 / zoom);
  }

  bool showsDetail(Rect card) =>
      !overview || (capture?.overlaps(card) ?? false);
}
