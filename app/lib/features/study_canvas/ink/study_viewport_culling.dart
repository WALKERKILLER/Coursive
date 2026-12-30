import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';

import 'canvas_ink_pictures.dart';
import '../model/study_document.dart';

const studyDenseCardCount = 32;
const _richTextWeightLimit = 16000;

/// Short-circuit on string lengths so estimating typesetting work never parses Markdown.
bool studyDenseScene(StudyDocument document) {
  if (document.cards.length >= studyDenseCardCount || document.strokes.length >= 512) {
    return true;
  }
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
  static const _cardMargin = 288.0;
  final pictures = CanvasInkPictures();
  StudyDocument? _document;
  VoidCallback? _unbind;
  final revision = ValueNotifier(0);
  final inkRevision = ValueNotifier(0);
  Rect _inkArea = Rect.zero;
  final _resident = <StudyCard>{};
  Rect _stage = Rect.zero, _coverage = Rect.zero;
  // Extremes of the resident edges let us detect the first departure in
  // constant time, independent of the number of cards under the transform.
  double _west = double.infinity, _north = double.infinity;
  double _east = double.negativeInfinity, _south = double.negativeInfinity;

  void _resetEdges() {
    _west = _north = double.infinity;
    _east = _south = double.negativeInfinity;
  }

  bool _wholeLesson = false;
  Rect? _lessonArea;
  Rect? capture;
  String? _searchHit;

  /// A search may reveal a card hidden behind a later one. Keep this in the
  /// viewport so no layer, export or document history entry changes.
  void revealSearchHit(StudyDocument document, StudyCard target) {
    final above = document
        .cardsIn(target.visualBounds)
        .skipWhile((c) => c != target)
        .skip(1);
    final next = above.any((c) => c.onCanvas && document.visible(c.layer))
        ? target.id
        : null;
    if (next == _searchHit) return;
    _searchHit = next;
    revision.value++;
  }

  bool clearSearchHit({String? except}) {
    if (_searchHit == null || _searchHit == except) return false;
    _searchHit = null;
    revision.value++;
    return true;
  }

  StudyCard? cardAt(StudyDocument document, Offset point) {
    final id = _searchHit;
    if (id != null && capture == null && identical(document, _document)) {
      final card = document.cardById(id);
      if (card != null &&
          card.onCanvas &&
          document.visible(card.layer) &&
          card.containsWorld(point)) {
        return card;
      }
    }
    return document.cardAt(point);
  }

  void reset() {
    _unbind?.call();
    _unbind = null;
    _document = null;
    _searchHit = null;
    pictures.clear();
    _resident.clear();
    _resetEdges();
    _wholeLesson = false;
    _lessonArea = null;
    _inkArea = _coverage = _stage = Rect.zero;
    capture = null;
  }

  void dispose() {
    reset();
    pictures.dispose();
    inkRevision.dispose();
    revision.dispose();
  }

  Rect get stage => _stage;
  Rect get coverage => _coverage;

  // New freehand marks may be placed in empty space outside the original
  // lesson. Include that paper without moving any positioned reader.
  Rect get inkArea => _inkArea;

  // Movement within the buffered stage needs no layout. Also release outgoing
  // cards on zoom-in, when the new viewport can fit entirely inside the old one.
  void cameraMoved(Rect view, double zoom) {
    if (_wholeLesson && capture == null) {
      if (!_inkArea.contains(view.topLeft) || !_inkArea.contains(view.bottomRight)) {
        _inkArea = view.inflate(_cardMargin / zoom);
        inkRevision.value++;
      }
      return;
    }
    if (_coverage.contains(view.topLeft) && _coverage.contains(view.bottomRight)) {
      final buffer = view.inflate(_cardMargin / zoom);
      if (buffer.left < _west && buffer.top < _north &&
          buffer.right > _east && buffer.bottom > _south) {
        return;
      }
    }
    revision.value++;
  }

  List<StudyCard> layout(
    Rect view,
    StudyDocument document, {
    Set<String> retain = const {},
    bool lesson = false,
  }) {
    if (document != _document) {
      if (_document != null) reset();
      _document = document;
      _unbind = document.listenForRetiredInk(pictures.retire);
    }
    _resetEdges();
    _wholeLesson = capture == null && document.cards.length < studyDenseCardCount &&
        (lesson || (retain.isNotEmpty && document.cards.every((card) => retain.contains(card.id))));
    final margin = _cardMargin / document.zoom;
    final area = view.inflate(margin);
    // A translating edge can bring a whole column in at once. Round only
    // the incoming strip. Nested stages have no strip crossing the scene.
    final shared = area.intersect(_stage);
    final sweeping = !_wholeLesson && !shared.isEmpty && shared != _stage && shared != area;
    if (!_wholeLesson) _lessonArea = null;
    var extent = area;
    if (_wholeLesson) {
      extent = _lessonArea ??= area;
      for (final card in document.cards) {
        extent = extent.expandToInclude(card.visualBounds);
      }
      for (final plugin in document.pluginObjects) {
        extent = extent.expandToInclude(plugin.rect);
      }
    }
    _stage = extent;
    // A dense ink history can span many screens even on a one-card board.
    // Only the ink layers need a new spatial query when the view leaves it.
    _inkArea = _wholeLesson && document.strokes.length < 512 ? extent : area;
    // Inspect the next strip in the same spatial query. Approaching readers
    // arrive before they become visible, empty margins cost no extra builds.
    final lead = 96 / document.zoom;
    final query = area.inflate(lead);
    var west = area.left, east = area.right, north = area.top, south = area.bottom;
    double reach(double gap, double span) {
      if (!sweeping) return lead;
      // Taper to the minimum lead at the corners. Every incoming reader
      // is eligible before it can become visible, even on a diagonal.
      final t = ((lead - gap) / (lead + span / 2)).clamp(0.0, 1.0);
      return lead + (margin - lead) * t * t;
    }

    final cards = <StudyCard>[];
    final candidates = _wholeLesson ? document.cards : document.cardsIn(query, include: retain);
    for (final card in candidates) {
      if (!card.onCanvas || !document.visible(card.layer)) continue;
      if (_wholeLesson || retain.contains(card.id)) {
        cards.add(card);
        continue;
      }
      final bounds = card.visualBounds;
      final x = math.max(view.left - bounds.right, bounds.left - view.right);
      final y = math.max(view.top - bounds.bottom, bounds.top - view.bottom);
      final rx = reach(y, view.height), ry = reach(x, view.width);
      if (bounds.overlaps(area) &&
          (!sweeping || _resident.contains(card) || x < rx && y < ry)) {
        _west = math.min(_west, bounds.right);
        _north = math.min(_north, bounds.bottom);
        _east = math.max(_east, bounds.left);
        _south = math.max(_south, bounds.top);
        cards.add(card);
        continue;
      }
      // One separating axis is enough. Panning along that edge shouldn't
      // trigger another layout while the card is still out of reach.
      if (x - rx >= y - ry) {
        if (bounds.right <= view.left) {
          west = math.max(west, bounds.right + rx);
        } else {
          east = math.min(east, bounds.left - rx);
        }
      } else if (bounds.bottom <= view.top) {
        north = math.max(north, bounds.bottom + ry);
      } else {
        south = math.min(south, bounds.top - ry);
      }
    }
    _resident
      ..clear()
      ..addAll(cards);
    _coverage = Rect.fromLTRB(west, north, east, south);
    if (_searchHit != null && document.cardById(_searchHit!) == null) _searchHit = null;
    if (_searchHit != null && capture == null) {
      final i = cards.indexWhere((c) => c.id == _searchHit);
      if (i >= 0 && i != cards.length - 1) cards.add(cards.removeAt(i));
    }
    return cards;
  }
}

/// Stored ink has its own full-resolution budget, separate from card faces.
class CanvasRasterBudget {
  CanvasRasterBudget(TargetPlatform platform, this.pixelRatio)
    : enabled = const {
        TargetPlatform.android,
        TargetPlatform.iOS,
        TargetPlatform.macOS,
      }.contains(platform);
  final bool enabled;
  final double pixelRatio;
  static const _mi = 1024 * 1024;

  int inkLimit({required bool preview}) => (preview ? 2 : 4) * _mi;

  int? inkPixels(Size size, double zoom) {
    final ratio = pixelRatio * zoom;
    if (!enabled ||
        size.isEmpty ||
        !size.isFinite ||
        !ratio.isFinite ||
        ratio <= 0 ||
        size.longestSide * ratio > 4096) {
      return null;
    }
    return (size.width * ratio).ceil() * (size.height * ratio).ceil();
  }

  bool fullResolutionInk(Size size, double zoom, {required bool preview}) {
    final cost = inkPixels(size, zoom);
    return cost != null && cost <= inkLimit(preview: preview);
  }

}
