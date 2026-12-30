import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show Matrix4, MatrixUtils;

import '../../../core/ink_erase.dart';
import '../../../l10n/l10n.dart';
import 'study_document.dart';
import 'study_history.dart' show captureTransform;

export 'study_card.dart' show cardHeaderHeight, StudyCardTransform;

double studyAngle(double radians) => math.atan2(math.sin(radians), math.cos(radians));

/// Hysteresis is measured against the unsnapped pointer angle, never the preview.
class StudyAngleSnap {
  double? locked;
  double update(double angle, {bool enabled = true}) {
    if (!enabled) {
      locked = null;
      return angle;
    }
    if (locked != null && (angle - locked!).abs() <= 7 * math.pi / 180) {
      return locked!;
    }
    final nearest = (angle / (math.pi / 4)).round() * math.pi / 4;
    locked = (angle - nearest).abs() <= 4 * math.pi / 180 ? nearest : null;
    return locked ?? angle;
  }
}

Set<String> sectionGraph(StudyDocument d, Set<String> ids) {
  if (!d.hasSections || !ids.any((id) => d.cardById(id)?.isSection == true)) return ids;
  return {
    ...ids,
    for (final c in d.cards)
      if (ids.contains(c.sectionId)) c.id,
  };
}

/// Selected geometry is previewed from one snapshot. No edit or history entry
/// is published until commit; PDF-native annotations are not part of this data.
class StudyTransformSession extends ChangeNotifier {
  factory StudyTransformSession(
    StudyDocument document,
    Set<String> cards,
    Set<String> ink, {
    required Offset pivot,
    bool nudge = false,
  }) {
    final group = sectionGraph(document, cards);
    return StudyTransformSession._(document, group, ink, pivot: pivot, nudge: nudge);
  }
  StudyTransformSession._(this.document, Set<String> cards, Set<String> ink, {required this.pivot, this.nudge = false})
    : singleCard = cards.length == 1 && ink.isEmpty,
      originals = [for (final c in document.cardsById(cards)) captureTransform(c)],
      originalInk = document
          .selectedInk(cards, ink)
          .where((s) => s.space == InkSpace.world || !cards.contains(s.anchor) && ink.contains(s.id))
          .toList() {
    allowed = document.canRotateSelection(cards, ink);
  }
  final bool singleCard, nudge;
  final StudyDocument document;
  final List<StudyCard> originals;
  final List<StudyStroke> originalInk;

  final Offset pivot;
  late final bool allowed;
  late final cardIds = originals.map((c) => c.id).toSet();
  late final strokeIds = originalInk.map((e) => e.id).toSet();
  late final links = document.connectionsFor(cardIds).toList();
  late final edgeIds = links.map((link) => link.id).toSet();
  late final derived = {
    for (final child in document.derivedCards)
      if (cardIds.contains(child.id) ||
          child.sources.any((a) => cardIds.contains(a.objectId) || a.strokeIds.any(strokeIds.contains)))
        child.id,
  };
  double _scale = 1, _angle = 0;
  Offset _translation = Offset.zero;
  Offset get translation => _translation;
  final _matrix = Matrix4.identity();
  bool get _translationOnly => _resizedFrame == null && _scale == 1 && _angle == 0;
  Offset project(Offset p) => MatrixUtils.transformPoint(_matrix, p);

  // An independent corner resize changes the frame while retaining ink
  // relative to the top left. Other operations share one world transform.
  Matrix4 localMatrix(Offset origin, {bool card = false}) {
    final result = Matrix4.translationValues(-origin.dx, -origin.dy, 0);
    final frame = _resizedFrame;
    if (card && frame != null) {
      final old = originals.single;
      result
        ..translateByDouble(frame.center.dx, frame.center.dy, 0, 1)
        ..rotateZ(old.rotation)
        ..scaleByDouble(frame.width / old.rect.width, frame.height / old.rect.height, 1, 1)
        ..rotateZ(-old.rotation)
        ..translateByDouble(-old.rect.center.dx, -old.rect.center.dy, 0, 1);
    } else {
      result.multiply(_matrix);
    }
    return result..translateByDouble(origin.dx, origin.dy, 0, 1);
  }

  Rect? _resizedFrame;
  bool _closed = false;
  bool get changed =>
      (_resizedFrame != null && _resizedFrame != originals.single.rect) ||
      (_scale - 1).abs() > 1e-9 ||
      studyAngle(_angle).abs() > 1e-9 ||
      _translation.distance > 1e-9;

  late final _limits = _scaleLimits();
  double limitScale(double value) => value.clamp(_limits.$1, _limits.$2);

  (double, double) _scaleLimits() {
    var lo = .05, hi = 20.0;
    for (final c in originals) {
      lo = math.max(lo, math.max(24 / c.rect.width, 24 / c.rect.height));
      lo = math.max(lo, .05 / c.contentScale);
      hi = math.min(hi, math.min(100000 / c.rect.width, 100000 / c.rect.height));
      hi = math.min(hi, 20 / c.contentScale);
      if (c.expandedH > 0) hi = math.min(hi, 100000 / c.expandedH);
      if (c.collapsed && c.unfoldedLayoutWidth != null) {
        final savedWidth = c.unfoldedLayoutWidth! * c.contentScale;
        lo = math.max(lo, 24 / savedWidth);
        hi = math.min(hi, 100000 / savedWidth);
      }
    }
    // Pick one feasible scale for the group so annotations stay registered.
    for (final stroke in originalInk) {
      lo = math.max(lo, document.worldStroke(stroke).minScale);
      hi = math.min(hi, document.worldStroke(stroke).maxScale);
    }
    return (math.min(lo, 1.0), math.max(hi, 1.0));
  }

  bool get resizesSingleCard => singleCard && originals.length == 1;

  void previewCorner(
    int corner,
    Offset delta, {
    bool centered = false,
    Size Function(Size raw, Size minimum)? resolve,
  }) {
    if (!delta.dx.isFinite || !delta.dy.isFinite) return;
    if (!resizesSingleCard) {
      throw StateError('Free resize requires one card');
    }
    final old = originals.single;
    final t = StudyCardTransform(old);
    final local = (t.toLocal(old.rect.center + delta) - t.toLocal(old.rect.center)) * old.contentScale;
    final dx = corner == 0 || corner == 3 ? -1.0 : 1.0;
    final dy = corner < 2 ? -1.0 : 1.0;
    final size = old.contentRect.size;
    final minimum = Size(
      math.max(24.0, math.min(size.width, 240 * old.contentScale)),
      math.max(24.0, math.min(size.height, 120 * old.contentScale)),
    );
    final raw = Size(
      (size.width + dx * local.dx * (centered ? 2 : 1)).clamp(minimum.width, 100000.0),
      (size.height + dy * local.dy * (centered ? 2 : 1)).clamp(minimum.height, 100000.0),
    );
    final resolved = resolve?.call(raw, minimum) ?? raw;
    final w = resolved.width, h = resolved.height;
    final dw = w - size.width, dh = h - size.height;
    Offset offset(double x, double y) =>
        Offset(x * math.cos(t.angle) - y * math.sin(t.angle), x * math.sin(t.angle) + y * math.cos(t.angle));
    final frame = Rect.fromCenter(
      center: centered ? old.rect.center : old.rect.center + offset(dx * dw / 2, dy * dh / 2),
      width: old.quarterTurns.isEven ? w : h,
      height: old.quarterTurns.isEven ? h : w,
    );
    // Canvas ink keeps its geometry relative to the card's top-left.
    _preview(
      resizedFrame: frame,
      translation: centered ? offset(-dw / 2, -dh / 2) : offset(dx < 0 ? -dw : 0, dy < 0 ? -dh : 0),
    );
  }

  void preview({double scale = 1, double angle = 0, Offset translation = Offset.zero}) =>
      _preview(scale: scale, angle: angle, translation: translation);

  void _preview({double scale = 1, double angle = 0, Offset translation = Offset.zero, Rect? resizedFrame}) {
    if (_closed ||
        !allowed ||
        !scale.isFinite ||
        !angle.isFinite ||
        !translation.dx.isFinite ||
        !translation.dy.isFinite) {
      return;
    }
    _resizedFrame = resizedFrame;
    _scale = scale == 1 ? 1 : limitScale(scale);
    _angle = angle;
    _translation = translation;
    _matrix.setIdentity();
    if (_scale == 1 && angle == 0) {
      _matrix.setTranslationRaw(translation.dx, translation.dy, 0);
    } else {
      _matrix
        ..setTranslationRaw(pivot.dx + translation.dx, pivot.dy + translation.dy, 0)
        ..rotateZ(angle)
        ..scaleByDouble(_scale, _scale, 1, 1)
        ..translateByDouble(-pivot.dx, -pivot.dy, 0, 1);
    }
    notifyListeners();
  }

  Rect inkBounds(StudyStroke stroke) =>
      strokeIds.contains(stroke.id) ? MatrixUtils.transformRect(_matrix, stroke.bounds) : stroke.bounds;

  StudyCard projectedCard(StudyCard old) {
    final frame = _translationOnly
        ? old.rect.shift(_translation)
        : _resizedFrame ??
              Rect.fromCenter(
                center: project(old.rect.center),
                width: old.rect.width * _scale,
                height: old.rect.height * _scale,
              );
    return StudyCard(
      id: old.id,
      type: old.type,
      layer: old.layer,
      rect: frame,
      rotation: _angle == 0 ? old.rotation : studyAngle(old.rotation + _angle),
      quarterTurns: old.quarterTurns,
      contentScale: (old.contentScale * _scale).clamp(.05, 20.0),
      expandedH: _resizedFrame == null
          ? (old.expandedH * _scale).clamp(0.0, 100000.0)
          : StudyCardTransform(old).expandedHeightForFrame(frame),
    );
  }

  StudyStroke projectedStroke(StudyStroke old) {
    if (old.space == InkSpace.world) return old.withPoints(old.mappedPoints(project), width: old.scaledWidth(_scale));
    final card = document.inkCard(old);
    final surface = card == null ? null : document.surfaceFor(card);
    if (surface == null) return old;
    final world = surface.project(old);
    return surface.encode(world.withPoints(world.mappedPoints(project), width: world.scaledWidth(_scale)));
  }

  bool commit() {
    if (_closed) return false;
    _closed = true;
    if (!allowed || !changed || originalInk.any((e) => !identical(document.strokeById(e.id), e))) {
      return false;
    }
    var resolved = false;
    for (var i = 0; i < originals.length; i++) {
      final old = originals[i];
      final current = document.cardById(old.id);
      if (current == null || current.positionLocked) return false;
      // A paste can finish between press and release. Move the imported
      // frame and undo to its native size, never to the progress indicator.
      if (current.generation != old.generation &&
          (old.generation == 'import-pending' || old.generation == 'audio-recording')) {
        originals[i] = captureTransform(current);
        resolved = true;
      }
    }
    if (resolved && _scale != 1) {
      final (min, max) = _scaleLimits();
      if (_scale < min || _scale > max) return false;
    }
    document.checkpointTransform(originals, originalInk, nudge: nudge);
    for (final old in originals) {
      final card = document.cardById(old.id)!;
      if (card.derivedAsideCard) card.settledPlacement = true;
      if (_translationOnly) {
        // Shift the four edges directly. Rebuilding from center/size can
        // change a fractional frame and trigger extra spatial updates.
        card.rect = old.rect.shift(_translation);
        continue;
      }
      final next = projectedCard(old);
      card.rect = next.rect;
      card.contentScale = next.contentScale;
      card.rotation = next.rotation;
      card.expandedH = next.expandedH;
    }
    for (final old in originalInk) {
      document.strokes[document.strokeSlot(old.id)] = projectedStroke(old);
    }
    if (originals.any((c) => (c.contentScale * _scale - 1).abs() > 1e-9)) {
      document.formatVersion = math.max(document.formatVersion, 7);
    } else if (_angle != 0 && originals.isNotEmpty) {
      document.formatVersion = math.max(document.formatVersion, 6);
    }
    document.changed();
    return true;
  }

  void cancel() => _closed = true;
}

Rect studyOriginalPaper(StudyCard card, double aspect) {
  final height = card.collapsed ? card.expandedH : card.contentRect.height;
  final area = Rect.fromLTWH(
    card.contentRect.left,
    card.contentRect.top + 36,
    card.contentRect.width,
    math.max(1, height - (card.type == 'pdfdoc' ? 72 : 36)),
  );
  final width = math.min(area.width, area.height * aspect);
  return Rect.fromCenter(center: area.center, width: width, height: width / aspect);
}

extension StudyPDFColumn on StudyDocument {
  void erasePDFInk(StudyCard card, int page, double aspect, List<Offset> trail, Size size, double radius, String mode) {
    final eraser = InkEraser(trail, size, radius, mode);
    final cut = <String, List<StudyStroke>>{};
    for (final s in inkOnCard(card.pdfColumn.isEmpty ? card.id : card.pdfColumn)) {
      if (!editable(s.layer) || s.space != InkSpace.pdf || s.page != page) continue;
      final parts = eraser
          .forStroke(s.width)
          .clipSamples(s.points, position: (p) => p.p, interpolate: InkPoint.lerp, bounds: s.bounds);
      if (parts.length == 1 && identical(parts.first, s.points)) continue;
      cut[s.id] = [for (final part in parts) s.withPoints(part, id: studyId())];
    }
    if (cut.isEmpty) return;
    checkpoint();
    strokes = [
      for (final s in strokes)
        if (cut.containsKey(s.id)) ...cut[s.id]! else s,
    ];
    changed();
  }

  List<StudyCard> pdfPages(String root) =>
      cards.where((c) => c.pdfColumn == root && c.type == 'pdf').toList()..sort((a, b) => a.page.compareTo(b.page));

  void beginPDFColumn(StudyCard root) {
    if (root.type != 'pdfdoc' || !cards.contains(root) || !canTransformCard(root)) {
      throw const FormatException('请先解锁文档和批注图层');
    }
    if (!canAddObjects(root.pageCount - pdfPages(root.id).length)) {
      throw FormatException(l10n.studyPdfExpansionLimit);
    }
    if (root.pdfColumn == root.id) return;
    checkpoint();
    root.pdfColumn = root.id;
    if (!root.collapsed) root.expandedH = root.rect.height;
    root.collapsed = true;
    root.rect = Rect.fromLTWH(root.rect.left, root.rect.top, root.rect.width, 60);
    changed();
  }

  void appendPDFPage(StudyCard root, int page, Map data) {
    if (!cards.contains(root) || root.pdfColumn != root.id) return;
    final pages = pdfPages(root.id);
    if (pages.any((c) => c.page == page)) return;
    if (!canAddObjects()) {
      throw FormatException(l10n.studyPdfExpansionLimit);
    }
    if (!canTransformCard(root) || pages.any((c) => !canTransformCard(c))) {
      throw const FormatException('请先解锁文档和批注图层');
    }
    final aspect = (data['width'] as num) / (data['height'] as num);
    if (!aspect.isFinite || aspect <= 0 || page < 1 || page > root.pageCount) {
      throw const FormatException('PDF 页面尺寸或页码无效');
    }
    final before = pages.where((c) => c.page < page).lastOrNull;
    final top = (before?.rect.bottom ?? root.rect.bottom) + 24;
    final card = StudyCard(
      id: studyId(),
      type: 'pdf',
      layer: root.layer,
      rect: Rect.fromLTWH(root.rect.left, top, root.rect.width, root.rect.width / aspect + 36),
      title: root.title,
      source: root.source,
      documentId: root.documentId,
      path: '${data['file']}',
      text: '${data['text'] ?? ''}',
      textBoxes: (data['boxes'] as List? ?? []).cast<Map>(),
      page: page,
      pageCount: root.pageCount,
      pageAspect: aspect,
      pdfColumn: root.id,
    );
    var nextTop = card.rect.bottom + 24;
    for (final after in pages.where((c) => c.page > page)) {
      final old = after.rect;
      transformCards({after.id}, old, Rect.fromLTWH(root.rect.left, nextTop, old.width, old.height));
      nextTop = after.rect.bottom + 24;
    }
    cards.add(card);
    changed();
  }

  void collapsePDFColumn(String id) {
    final root = cards.where((c) => c.id == id && c.type == 'pdfdoc').firstOrNull;
    if (root == null) throw const FormatException('主文档已删除，请先撤销删除');
    final pages = pdfPages(id);
    if (!canTransformCard(root) || pages.any((c) => !canTransformCard(c))) {
      throw const FormatException('请先解锁文档和批注图层');
    }
    checkpoint();
    final byId = {for (final p in pages) p.id: p};
    connections = [
      for (final c in connections)
        c.copy(from: byId.containsKey(c.from) ? root.id : c.from, to: byId.containsKey(c.to) ? root.id : c.to),
    ]..removeWhere((c) => c.from == c.to);
    cards.removeWhere((c) => byId.containsKey(c.id));
    root.pdfColumn = '';
    root.collapsed = false;
    root.rect = Rect.fromLTWH(root.rect.left, root.rect.top, root.rect.width, math.max(240, root.expandedH));
    changed();
  }
}
