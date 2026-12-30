import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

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
    final above = document.cardsIn(target.visualBounds).skipWhile((c) => c != target).skip(1);
    final next = above.any((c) => c.onCanvas && document.visible(c.layer)) ? target.id : null;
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
      if (card != null && card.onCanvas && document.visible(card.layer) && card.containsWorld(point)) {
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
      if (buffer.left < _west && buffer.top < _north && buffer.right > _east && buffer.bottom > _south) {
        return;
      }
    }
    revision.value++;
  }

  List<StudyCard> layout(Rect view, StudyDocument document, {Set<String> retain = const {}, bool lesson = false}) {
    if (document != _document) {
      if (_document != null) reset();
      _document = document;
      _unbind = document.listenForRetiredInk(pictures.retire);
    }
    _resetEdges();
    _wholeLesson =
        capture == null &&
        document.cards.length < studyDenseCardCount &&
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
      if (bounds.overlaps(area) && (!sweeping || _resident.contains(card) || x < rx && y < ry)) {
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
    : enabled = const {TargetPlatform.android, TargetPlatform.iOS, TargetPlatform.macOS}.contains(platform);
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

typedef _Key = (Object, bool);
typedef _Batch = ({List<_Key> keys, Picture picture, int samples});

/// Each picture records up to 64 consecutive strokes, in document order.
/// Its first key locates a candidate. Every stroke and tone must still match
/// before playback, including after edits, cropping the view, undo and redo.
class CanvasInkPictures {
  CanvasInkPictures({this.maxPictures = 4096, this.maxPoints = 262144});

  /// Active only in debug builds and never retains the owning document.
  static void Function(int pictures, int points)? debugOnRecord;
  static const batchSize = 64;
  final int maxPictures, maxPoints;
  // A prefix may be a short view of a much larger in-flight list. A weak
  // identity token lets the sample buffer die independently of its picture.
  final _identity = Expando<Object>();
  final _entries = <_Key, _Batch>{};
  // Each reverse reference belongs to a bounded batch. Index tokens, never
  // sample lists, so even a removal of the *first* mark frees its old picture.
  final _owners = <Object, Set<_Key>>{};
  final eraseRevision = ValueNotifier(0);
  int? _frame;

  void scheduleErase([bool Function()? flushErase]) {
    _frame ??= SchedulerBinding.instance.scheduleFrameCallback((_) {
      _frame = null;
      if (flushErase?.call() ?? true) eraseRevision.value++;
    });
  }

  void endErase() {
    if (_frame case final frame?) {
      SchedulerBinding.instance.cancelFrameCallbackWithId(frame);
      _frame = null;
    }
  }

  void retire(StudyStroke? stroke) {
    if (stroke == null) return clear();
    final owners = _owners.remove(_identity[stroke]);
    if (owners == null) return;
    for (final key in owners) {
      _release(_entries.remove(key)!);
    }
  }

  int _points = 0;
  int get length => _entries.length;
  int get points => _points;

  _Key _key((StudyStroke, bool) row) => (_identity[row.$1] ??= Object(), row.$2);

  bool _matches(_Batch batch, List<(StudyStroke, bool)> ink, int start) {
    if (start + batch.keys.length > ink.length) return false;
    for (int i = 1; i < batch.keys.length; i++) {
      if (batch.keys[i] != _key(ink[start + i])) return false;
    }
    return true;
  }

  void paint(Canvas c, List<(StudyStroke, bool)> ink) {
    for (int i = 0; i < ink.length;) {
      final row = ink[i];
      // Oversize legacy highlighters must still composite in a single pass.
      if (row.$1.points.length > maxPoints || maxPictures < 1) {
        row.$1.recordInk(c, dark: row.$2);
        i++;
        continue;
      }
      final key = _key(row);
      var batch = _entries.remove(key);
      if (batch != null && !_matches(batch, ink, i)) {
        _release(batch);
        batch = null;
      }
      batch ??= _record(ink, i);
      _entries[key] = batch;
      c.drawPicture(batch.picture);
      i += batch.keys.length;
    }
  }

  _Batch _record(List<(StudyStroke, bool)> ink, int start) {
    final keys = <_Key>[];
    final recorder = PictureRecorder();
    final canvas = Canvas(recorder);
    int samples = 0;
    for (var i = start; i < ink.length && keys.length < batchSize; i++) {
      final row = ink[i];
      final key = _key(row);
      // Splice a newly visible prefix without disturbing a cached suffix.
      if (_entries.containsKey(key) || samples + row.$1.points.length > maxPoints) {
        break;
      }
      keys.add(key);
      samples += row.$1.points.length;
      row.$1.recordInk(canvas, dark: row.$2);
    }
    while (_entries.length >= maxPictures || _points + samples > maxPoints) {
      _release(_entries.remove(_entries.keys.first)!);
    }
    for (final key in keys) {
      (_owners[key.$1] ??= {}).add(keys.first);
    }
    _points += samples;
    assert(() {
      debugOnRecord?.call(length + 1, _points);
      return true;
    }());
    return (keys: keys, picture: recorder.endRecording(), samples: samples);
  }

  void _release(_Batch batch) {
    for (final key in batch.keys) {
      final owners = _owners[key.$1];
      owners?.remove(batch.keys.first);
      if (owners != null && owners.isEmpty) _owners.remove(key.$1);
    }
    _points -= batch.samples;
    batch.picture.dispose();
  }

  void dispose() {
    clear();
    eraseRevision.dispose();
  }

  void clear() {
    endErase();
    for (final batch in _entries.values) {
      _release(batch);
    }
    _entries.clear();
  }
}
