import 'dart:async';

import 'package:coursive/core/api.dart';
import 'package:coursive/core/contracts.g.dart';
import 'package:coursive/features/study_canvas/model/study_document.dart';
import 'package:coursive/features/study_canvas/study_canvas.dart';
import 'package:coursive/l10n/l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/study_canvas.dart' as fixture;
import 'support/study_ink.dart' show sheet, stroke;

/// Keeps what a deletion removed, like the canvas history.
class _History extends fixture.DelayedCanvasSaveApi {
  _History(super.doc);
  Map<String, dynamic> before = {};
  List<DeletedCard> listed = [];
  final requests = <RestoreCard>[];
  int pages = 0;
  Object? refuse;
  Completer<void>? answer;

  @override
  Future<DeletedCards> deletedCards(String id, {int offset = 0}) async {
    pages++;
    final rest = listed.skip(offset).toList();
    return DeletedCards(cards: rest.take(50).toList(), more: rest.length > 50);
  }

  @override
  Future<RestoredCard> restoreDeletedCard(String id, String card, RestoreCard request) async {
    requests.add(request);
    await answer?.future;
    if (refuse case final error?) throw error;
    final revision = (doc['revision'] as int) + 1;
    List<Map<String, dynamic>> back(String field, bool Function(Map row) mine) => [
      ...rows(field),
      for (final row in before[field] as List? ?? const [])
        if (mine(row as Map)) {...row as Map<String, dynamic>},
    ];
    doc = {
      ...doc,
      'objects': back('objects', (r) => r['id'] == card),
      'strokes': back('strokes', (r) => r['anchor'] == card),
      'connections': back('connections', (r) => r['from'] == card || r['to'] == card),
      'revision': revision,
      'base_hash': 'restored-$revision',
    };
    syncEvents.add({
      'type': 'canvas_changed',
      'data': {'canvas_id': id},
    });
    return RestoredCard(card: card, baseHash: 'restored-$revision');
  }
}

DeletedCard _row(String id, {String title = '文字笔记', String excerpt = ''}) => DeletedCard(
  id: id,
  type: 'text',
  title: title,
  excerpt: excerpt,
  deletedAt: DateTime.now().subtract(const Duration(minutes: 5)).millisecondsSinceEpoch,
  revision: 'revision-$id',
);

StudyCard _card(String id, double x) => StudyCard(
  id: id,
  type: 'text',
  layer: 'main',
  title: '文字笔记',
  text: '正文 $id',
  rect: Rect.fromLTWH(x, 200, 200, 120),
);

Future<void> _openList(WidgetTester t) async {
  await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await t.sendKeyEvent(LogicalKeyboardKey.keyP);
  await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await t.pumpAndSettle();
  await t.enterText(find.byKey(const ValueKey('canvas-command-search')), l10n.studyDeletedCards);
  await t.pumpAndSettle();
  await t.tap(find.byKey(const ValueKey('canvas/deleted')));
  await t.pumpAndSettle();
}

void main() {
  /// A canvas where `b`, its ink and a connection were deleted and saved.
  Future<(_History, GlobalKey<StudyCanvasState>)> open(WidgetTester t) async {
    final d = sheet()
      ..cards.addAll([_card('a', 40), _card('b', 300)])
      ..connections.add(StudyConnection('ab', 'a', 'b', ''))
      ..strokes.add(stroke('ink').withPoints([const InkPoint(Offset(20, 40), .5)], anchor: 'b'));
    final before = d.json();
    d.connections.clear();
    d.strokes.clear();
    d.cards.removeLast();
    final api = _History({...d.json(), 'base_hash': 'first'})
      ..before = before
      ..listed = [_row('b', excerpt: '正文 b')];
    return (api, await fixture.open(t, api));
  }

  testWidgets('a restored card returns with its ink and connection as one undo step', (t) async {
    final (api, key) = await open(t);
    final doc = key.currentState!.document!..addStroke(stroke('mine'));
    await _openList(t);
    expect(api.saveAttempts, 1, reason: 'unsaved work is saved before the history is read');
    expect(find.text('正文 b'), findsOneWidget);
    expect(find.textContaining('5 分钟前'), findsOneWidget);
    api.answer = Completer();
    await t.tap(find.text(l10n.commonRestore));
    await t.pump(const Duration(milliseconds: 200));
    api.answer!.complete();
    await t.pumpAndSettle();
    expect(find.text(l10n.studyDeletedHint), findsNothing);
    expect(key.currentState!.document, same(doc), reason: 'the canvas was not reloaded');
    expect(doc.cards.map((c) => c.id), ['a', 'b']);
    expect(doc.strokes.map((s) => s.id), unorderedEquals(['mine', 'ink']));
    expect(doc.connections.single.id, 'ab');
    expect((api.requests.single.revision, api.requests.single.layer), ('revision-b', doc.activeLayer));

    await doc.undo();
    expect(doc.cards.map((c) => c.id), ['a']);
    expect(doc.strokes.single.id, 'mine');
    expect(doc.connections, isEmpty);
    await key.currentState!.flush();
    expect(api.rows('objects').map((c) => c['id']), ['a']);
    doc.redo();
    expect(doc.cards.map((c) => c.id), ['a', 'b']);
    await doc.undo();
    await doc.undo();
    expect(doc.strokes, isEmpty, reason: 'steps from before the restore still work');
    await fixture.close(t);
  });

  testWidgets('a refused restore stays in the list with its reason', (t) async {
    final (api, key) = await open(t);
    api.refuse = ApiError(409, '这张卡片已在画布上');
    await _openList(t);
    await t.tap(find.text(l10n.commonRestore));
    await t.pumpAndSettle();
    expect(find.text('这张卡片已在画布上'), findsOneWidget);
    expect(find.text(l10n.commonRestore), findsOneWidget);
    expect(key.currentState!.document!.cards, hasLength(1));
    await t.tap(find.text(l10n.commonClose));
    await t.pumpAndSettle();
    await fixture.close(t);
  });

  testWidgets('a long list loads by page and an empty one says so', (t) async {
    final (api, _) = await open(t);
    api.listed = [for (var i = 0; i < 53; i++) _row('$i', title: '卡片 $i')];
    await _openList(t);
    final list = find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).last;
    await t.scrollUntilVisible(find.text(l10n.commonMore), 400, scrollable: list);
    await t.tap(find.text(l10n.commonMore));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.text('卡片 52'), 400, scrollable: list);
    expect(find.text(l10n.commonMore), findsNothing);
    expect(api.pages, 2);
    await t.tap(find.text(l10n.commonClose));
    await t.pumpAndSettle();
    api.listed = [];
    await _openList(t);
    expect(find.text(l10n.studyDeletedNone), findsOneWidget);
    await t.tap(find.text(l10n.commonClose));
    await t.pumpAndSettle();
    await fixture.close(t);
  });
}
