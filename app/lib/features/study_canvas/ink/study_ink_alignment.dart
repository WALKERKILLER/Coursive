import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../model/study_document.dart';

class _Glyph {
  _Glyph(StudyStroke s) : box = s.bounds, ink = [s];
  Rect box;
  final List<StudyStroke> ink;
  void add(StudyStroke s) {
    box = box.expandToInclude(s.bounds);
    ink.add(s);
  }
}

double _median(List<double> values) {
  values.sort();
  return values[values.length ~/ 2];
}

/// A conservative, single-line fit. Reject ambiguous 2D layouts instead of
/// moving a numerator, exponent, radical or matrix row independently.
List<StudyStroke>? alignedInk(StudyDocument d, Set<String> ids) {
  if (ids.isEmpty || ids.length > 1500 || d.inkPointCount > 500000) return null;
  final ink = d.strokes.where((s) => ids.contains(s.id)).toList();
  if (ink.length != ids.length ||
      ink.any(
        (s) =>
            s.tool != 'pen' ||
            !isLiveInk(d, s) ||
            !d.editable(s.layer) ||
            s.anchor != ink.first.anchor ||
            s.page != ink.first.page ||
            s.layer != ink.first.layer,
      )) {
    return null;
  }
  final gestures = ink.map((s) => s.gesture).toSet();
  if (d.strokes.any((s) => gestures.contains(s.gesture) && !ids.contains(s.id))) {
    return null;
  }
  return alignedInkSamples(ink);
}

List<StudyStroke>? alignedInkSamples(List<StudyStroke> ink) {
  final h = inkLineHeight(ink);
  final glyphs = <_Glyph>[];
  ink.sort((a, b) => a.bounds.left.compareTo(b.bounds.left));
  for (final s in ink) {
    final b = s.bounds;
    if (b.width > h * 2.4 || b.height > h * 1.8) return null;
    final prev = glyphs.lastOrNull;
    if (prev == null || b.left > prev.box.right + .03 * h) {
      glyphs.add(_Glyph(s));
    } else {
      if ((b.center.dy - prev.box.center.dy).abs() > h * .86) return null;
      prev.add(s);
      if (prev.box.height > h * 1.8 || prev.box.width > h * 2.3) return null;
    }
  }
  if (glyphs.length < 2) return null;
  final height = _median([for (final g in glyphs) g.box.height]);
  if (height < 5 || glyphs.any((g) => g.box.height < height * .58 || g.box.height > height * 1.5)) {
    return null;
  }
  final slopes = <double>[];
  for (final (i, a) in glyphs.indexed) {
    for (final j in {i + 1, i + 3, glyphs.length - 1}) {
      if (j >= glyphs.length || j == i) continue;
      final b = glyphs[j].box;
      final dx = b.center.dx - a.box.center.dx;
      if (dx > height * .35) slopes.add((b.bottom - a.box.bottom) / dx);
    }
  }
  if (slopes.isEmpty) return null;
  final slope = _median(slopes);
  if (!slope.isFinite || slope.abs() > .32) return null;
  final origin = glyphs.first.box.center.dx;
  final intercept = _median([for (final g in glyphs) g.box.bottom - slope * (g.box.center.dx - origin)]);
  final target = _median([for (final g in glyphs) g.box.bottom]);
  final angle = -math.atan(slope);
  final sin = math.sin(angle), cos = math.cos(angle);
  final out = <StudyStroke>[];
  for (final g in glyphs) {
    final center = g.box.bottomCenter;
    if ((center.dy - intercept - slope * (center.dx - origin)).abs() > .26 * height) {
      return null;
    }
    final scale = (height / g.box.height).clamp(.90, 1.10);
    Offset transform(Offset p) {
      final x = (p.dx - center.dx) * scale, y = (p.dy - center.dy) * scale;
      return Offset(center.dx + cos * x - sin * y, target + sin * x + cos * y);
    }

    for (final s in g.ink) {
      final mapped = s.mappedPoints(transform);
      if (mapped.any((p) => !p.p.isFinite || p.pressure < 0 || p.pressure > 1 || !p.pressure.isFinite)) {
        return null;
      }
      out.add(s.withPoints(mapped));
    }
  }
  return out;
}

void applyAlignedInk(StudyDocument d, List<StudyStroke> ink) {
  d.checkpointTransform([], ink.map((s) => d.strokeById(s.id)!).toList());
  for (final s in ink) {
    d.strokes[d.strokeSlot(s.id)] = s;
  }
  d.changed();
}

Future<bool> previewAlignment(BuildContext context, List<StudyStroke> ink) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.inkLevel),
        content: SizedBox(width: 500, height: 160, child: CustomPaint(painter: _InkLine(ink))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l10n.commonCancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(l10n.inkLevelApply)),
        ],
      ),
    ) ??
    false;

class _InkLine extends CustomPainter {
  _InkLine(this.ink);
  final List<StudyStroke> ink;
  @override
  void paint(Canvas canvas, Size size) {
    final r = ink.map((s) => s.bounds).reduce((a, b) => a.expandToInclude(b)).inflate(6);
    final scale = math.min(size.width / r.width, size.height / r.height);
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(scale);
    canvas.translate(-r.center.dx, -r.center.dy);
    for (final s in ink) {
      s.recordInk(canvas);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_InkLine old) => ink != old.ink;
}

/// Session-only. Resolve IDs against the current document so history, erasing,
/// changing pages and hiding layers cannot resurrect a stale capture.
class InkJournal {
  static final _books = Expando<InkJournal>();
  static InkJournal of(StudyDocument d) => _books[d] ??= InkJournal();
  final _events = <(String, DateTime)>[];
  void commit(Iterable<StudyStroke> ink, {DateTime? at}) {
    final now = at ?? DateTime.now();
    for (final s in ink) {
      if (s.tool == 'pen') _events.add((s.id, now));
    }
    if (_events.length > 2048) _events.removeRange(0, _events.length - 2048);
  }

  InkCluster? recent(StudyDocument d, {DateTime? at}) {
    final now = at ?? DateTime.now();
    final trail = <StudyStroke>[];
    var previous = now;
    for (final (id, time) in _events.reversed) {
      if (previous.difference(time) > const Duration(minutes: 5)) break;
      final s = d.strokeById(id);
      if (s == null || !isLiveInk(d, s)) continue;
      if (trail.isNotEmpty && (s.anchor != trail.first.anchor || s.page != trail.first.page)) {
        break;
      }
      trail.add(d.worldStroke(s));
      previous = time;
    }
    if (trail.isEmpty) return null;
    final h = inkLineHeight(trail.take(80));
    var line = trail.first.bounds, box = line;
    final ids = <String>{trail.first.id};
    for (final s in trail.skip(1)) {
      final b = s.bounds;
      final dy = line.center.dy - b.center.dy;
      final gap = math.max(b.left - line.right, line.left - b.right);
      final same = dy.abs() <= h * .82 && gap <= h * 2.35;
      // In reverse reading order the right end of a previous row must
      // return towards the same column. Never bridge a blank gutter.
      final above =
          dy > h * .65 && dy <= h * 2.35 && gap <= 1.2 * h && b.right >= line.left - h && b.left <= line.right + 2 * h;
      if (!same && !above) break;
      line = same ? line.expandToInclude(b) : b;
      box = box.expandToInclude(b);
      ids.add(s.id);
    }
    return InkCluster(ids, box.inflate(math.max(4, h * .22)), trail.first.bounds.center);
  }
}

bool isLiveInk(StudyDocument d, StudyStroke s) {
  if (!d.strokeVisible(s)) return false;
  if (s.anchor.isEmpty) return true;
  final card = d.inkCard(s);
  return card != null && card.onCanvas && d.visible(card.layer);
}

double inkLineHeight(Iterable<StudyStroke> strokes) {
  final heights = <double>[];
  for (final s in strokes) {
    final b = s.bounds;
    if (b.height >= 4 * s.width && b.width <= b.height * 3 && b.height <= math.max(120, s.width * 48)) {
      heights.add(b.height);
    }
  }
  heights.sort();
  return heights.isEmpty ? 22 : heights[heights.length ~/ 2];
}

class InkCluster {
  InkCluster(this.ids, this.bounds, this.last);
  final Set<String> ids;
  final Rect bounds;
  final Offset last;
  InkCluster crop(Rect next) => InkCluster(ids, next, last);
  List<StudyStroke> live(StudyDocument d) => [
    for (final id in ids)
      if (d.strokeById(id) case final s?)
        if (isLiveInk(d, s) && d.worldStroke(s).bounds.overlaps(bounds)) d.worldStroke(s),
  ]..sort((a, b) => d.strokeSlot(a.id).compareTo(d.strokeSlot(b.id)));
}

/// Only visible material is eligible. Do not silently choose between peers.
List<StudyCard> nearbyMaterial(StudyDocument d, Rect view, Offset? ink) {
  if (view.isEmpty || !view.isFinite) return [];
  final origin = ink != null && view.contains(ink) ? ink : view.center;
  final ranked = <(double, StudyCard)>[];
  for (final card in d.cards) {
    if (!card.onCanvas ||
        card.collapsed ||
        !d.visible(card.layer) ||
        !const {'pdfdoc', 'pdf', 'image', 'material', 'document', 'markdown'}.contains(card.type)) {
      continue;
    }
    final rect = card.visualBounds.intersect(view);
    if (rect.isEmpty) continue;
    final delta = origin - Offset(origin.dx.clamp(rect.left, rect.right), origin.dy.clamp(rect.top, rect.bottom));
    final distance = delta.distance / view.longestSide;
    final ratio = rect.width * rect.height / (view.width * view.height);
    ranked.add((distance - .18 * math.sqrt(ratio), card));
  }
  ranked.sort((a, b) => a.$1.compareTo(b.$1));
  return [
    for (final item in ranked.take(4))
      if (item.$1 - ranked.first.$1 <= .07) item.$2,
  ];
}
