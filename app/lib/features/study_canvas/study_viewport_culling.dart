import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';

import 'canvas_ink_pictures.dart';
import 'study_document.dart';

const _richTextWeightLimit = 16000;

/// Short-circuit on string lengths so estimating typesetting work never parses Markdown.
bool studyDenseScene(StudyDocument document) {
  if (document.cards.length >= 32 || document.strokes.length >= 512) {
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
  final revision = ValueNotifier(0);
  Timer? _settle;
  Rect? _stage;
  double _stageZoom = 0;
  double get stageZoom => _stageZoom;
  Rect _inner = Rect.zero;
  final _large = <String>{};
  Set<String> _previous = const {};
  double _zoom = 1;
  void reset() {
    _settle?.cancel();
    _settle = null;
    _stage = null;
    _stageZoom = 0;
    _zoom = 1;
    pictures.clear();
    _large.clear();
    _previous = const {};
    _inner = Rect.zero;
    overview = false;
    capture = null;
  }

  bool overview = false;
  Rect? capture;

  void dispose() {
    reset();
    revision.dispose();
  }

  static bool _covers(Rect? area, Rect view) =>
      area != null &&
      area.contains(view.topLeft) &&
      area.contains(view.bottomRight);

  void cameraMoved(Rect view, double zoom) {
    if (!_covers(_inner, view) ||
        !_covers(_stage, view) ||
        overview != _overviewAt(zoom)) {
      revision.value++;
    }
    _settle?.cancel();
    if (_zoom != zoom) {
      _settle = Timer(
        const Duration(milliseconds: 300),
        () => revision.value++,
      );
    }
  }

  /// Dense worlds keep a fixed compositor origin across nearby views. A
  /// changed resolution is applied after navigation, not per pointer event.
  Rect stageFor(
    Rect view,
    double zoom, {
    required bool dense,
    required bool pinching,
  }) {
    final compact = dense || overview;
    if (compact &&
        _covers(_stage, view) &&
        (pinching || (zoom >= _stageZoom * .72 && zoom <= _stageZoom * 1.45))) {
      return _stage!;
    }
    _stageZoom = zoom;
    // In overview, bound the ink query to the thumbnail overscan. A
    // proportion of a large display can otherwise include entire extra rows.
    final margin = overview
        ? _cardMargin / zoom
        : view.longestSide * (dense ? .35 : 1);
    return _stage = view.inflate(margin);
  }

  bool _overviewAt(double zoom) => overview ? zoom < .36 : zoom < .30;

  Rect layout(Rect view, double zoom) {
    _previous = Set.of(_large);
    _large.clear();
    _zoom = zoom;
    overview = _overviewAt(zoom);
    final cards = view.inflate(_cardMargin / zoom);
    // Thumbnails and ink already have matching overscan. Publish one layout
    // as the view leaves it. Keep early mounting for full-size readers.
    _inner = overview ? cards : view.inflate(192 / zoom);
    return cards;
  }

  // A large, still-readable card can stay live inside a field of thumbnails.
  // The two sets hold only the current and previous mounted stage.
  bool showCard(StudyCard card) {
    final bounds = card.visualBounds;
    if (!overview || (capture?.overlaps(bounds) ?? false)) return true;
    final threshold = _previous.contains(card.id) ? 200 : 240;
    if (card.contentRect.shortestSide * _zoom < threshold) return false;
    _large.add(card.id);
    return true;
  }

  bool showsDetail(StudyCard card) =>
      !overview ||
      _large.contains(card.id) ||
      (capture?.overlaps(card.visualBounds) ?? false);
}

/// Pixel budgets are per mounted world, not per card. At most 6 Mi pixels
/// for navigation, 4 Mi for history and 2 Mi for a live stroke prefix.
/// Only a temporary navigation preview may run below display resolution.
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
  int _remaining = 6 * _mi;

  int? _pixels(Size size, double ratio) {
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

  bool reserveCard(Size size, double ratio) {
    final cost = _pixels(size, ratio);
    if (cost == null || cost > _remaining) return false;
    _remaining -= cost;
    return true;
  }

  bool fullResolutionInk(Size size, double zoom, {required bool preview}) {
    final cost = _pixels(size, pixelRatio * zoom);
    return cost != null && cost <= (preview ? 2 : 4) * _mi;
  }

  double previewRatio(Size stage, double zoom) => math.min(
    pixelRatio * zoom,
    math.min(
      3072 / stage.longestSide,
      math.sqrt(1.25 * _mi / stage.width / stage.height),
    ),
  );
}
