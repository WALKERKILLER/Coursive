import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../core/ink_erase.dart';
import 'study_document.dart';

Rect expandedPDFFrame(StudyCard card) => card.collapsed
    ? Rect.fromLTWH(
        card.rect.left,
        card.rect.top,
        card.rect.width,
        card.expandedH > 0 ? card.expandedH : 240,
      )
    : card.rect;

/// Unit page coordinates remain attached to the printed page as cards move or rotate.
class StudyPDFPaper {
  StudyPDFPaper(StudyCard card, double aspect) {
    final frame = expandedPDFFrame(card);
    final size = card.quarterTurns.isEven ? frame.size : frame.size.flipped;
    final bodyHeight = math.max(1.0, size.height - (card.wholePdf ? 72 : 36));
    final width = math.min(size.width, bodyHeight * aspect);
    final areaTop = frame.center.dy - size.height / 2 + 36;
    rect = Rect.fromCenter(
      center: Offset(frame.center.dx, areaTop + bodyHeight / 2),
      width: width,
      height: width / aspect,
    );
    toWorld = Matrix4.identity()
      ..translateByDouble(frame.center.dx, frame.center.dy, 0, 1)
      ..rotateZ(card.rotation + card.quarterTurns * math.pi / 2)
      ..translateByDouble(
        rect.left - frame.center.dx,
        rect.top - frame.center.dy,
        0,
        1,
      )
      ..scaleByDouble(rect.width, rect.height, 1, 1);
  }

  late final Rect rect;
  late final Matrix4 toWorld;
  late final Matrix4 toPage = Matrix4.inverted(toWorld);
}

StudyStroke Function(StudyStroke) _transferPDFInk(
  StudyCard from,
  StudyCard to,
  double aspect,
  int page,
) {
  late final source = StudyPDFPaper(from, aspect),
      target = StudyPDFPaper(to, aspect);
  late final transform = target.toWorld.multiplied(source.toPage);
  return (stroke) => stroke.copyWith(
    anchor: to.id,
    page: page,
    points: [
      for (final p in stroke.points)
        InkPoint(MatrixUtils.transformPoint(transform, p.p), p.pressure),
    ],
    width: stroke.width * target.rect.width / source.rect.width,
  );
}

extension StudyPDFColumn on StudyDocument {
  void erasePDFInk(
    StudyCard card,
    int page,
    double aspect,
    List<Offset> trail,
    Size size,
    double radius,
    String mode,
  ) {
    final paper = StudyPDFPaper(card, aspect);
    final eraser = InkEraser(trail, size, radius, mode);
    final next = <StudyStroke>[];
    var touched = false;
    for (final s in strokes) {
      if (s.anchor != card.id ||
          !editable(s.layer) ||
          !(s.page == page || (s.page == 0 && card.page == page))) {
        next.add(s);
        continue;
      }
      final fragments = eraser.clipSamples(
        s.points,
        position: (sample) =>
            MatrixUtils.transformPoint(paper.toPage, sample.p),
        interpolate: InkPoint.lerp,
        bounds: MatrixUtils.transformRect(paper.toPage, s.bounds),
      );
      if (fragments.length == 1 && identical(fragments.first, s.points)) {
        next.add(s);
        continue;
      }
      touched = true;
      for (final f in fragments) {
        next.add(s.copyWith(id: studyId(), points: f));
      }
    }
    if (touched) {
      checkpoint();
      strokes = next;
      changed();
    }
  }

  List<StudyCard> pdfPages(String root) =>
      cards.where((c) => c.pdfColumn == root && c.pageOnly).toList()
        ..sort((a, b) => a.page.compareTo(b.page));

  void beginPDFColumn(StudyCard root) {
    if (!root.wholePdf || !cards.contains(root) || !canTransformCard(root)) {
      throw const FormatException('请先解锁文档和批注图层');
    }
    if (cards.length + root.pageCount - pdfPages(root.id).length > 2000) {
      throw const FormatException('展开后超过画布 2000 张卡片上限');
    }
    if (root.pdfColumn == root.id) return;
    checkpoint();
    root.pdfColumn = root.id;
    if (!root.collapsed) root.expandedH = root.rect.height;
    root.collapsed = true;
    root.rect = Rect.fromLTWH(
      root.rect.left,
      root.rect.top,
      root.rect.width,
      60,
    );
    changed();
  }

  void appendPDFPage(StudyCard root, int page, Map data) {
    if (!cards.contains(root) || root.pdfColumn != root.id) return;
    final pages = pdfPages(root.id);
    if (pages.any((c) => c.page == page)) return;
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
      pageOnly: true,
      layer: root.layer,
      rect: Rect.fromLTWH(
        root.rect.left,
        top,
        root.rect.width,
        root.rect.width / aspect + 36,
      ),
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
      transformCards(
        {after.id},
        old,
        Rect.fromLTWH(root.rect.left, nextTop, old.width, old.height),
      );
      nextTop = after.rect.bottom + 24;
    }
    final transfer = _transferPDFInk(root, card, aspect, page);
    strokes = [
      for (final s in strokes)
        if (s.anchor == root.id &&
            (s.page == page || (s.page == 0 && root.page == page)))
          transfer(s)
        else
          s,
    ];
    cards.add(card);
    changed();
  }

  void collapsePDFColumn(String id) {
    final root = cards.where((c) => c.id == id && c.wholePdf).firstOrNull;
    if (root == null) throw const FormatException('主文档已删除，请先撤销删除');
    final pages = pdfPages(id);
    if (!canTransformCard(root) || pages.any((c) => !canTransformCard(c))) {
      throw const FormatException('请先解锁文档和批注图层');
    }
    checkpoint();
    final transfers = {
      for (final page in pages)
        page.id: _transferPDFInk(page, root, page.pageAspect, page.page),
    };
    strokes = [
      for (final stroke in strokes)
        transfers[stroke.anchor]?.call(stroke) ?? stroke,
    ];
    connections = [
      for (final link in connections)
        link.copy(
          from: transfers.containsKey(link.from) ? root.id : null,
          to: transfers.containsKey(link.to) ? root.id : null,
        ),
    ]..removeWhere((link) => link.from == link.to);
    cards.removeWhere((c) => transfers.containsKey(c.id));
    root.rect = expandedPDFFrame(root);
    root.pdfColumn = '';
    root.collapsed = false;
    changed();
  }
}
