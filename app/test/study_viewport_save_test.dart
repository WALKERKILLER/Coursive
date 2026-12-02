import 'dart:async';
import 'dart:convert';

import 'package:coursive/features/study_canvas/study_document.dart';
import 'package:coursive/features/study_canvas/study_canvas.dart' show CanvasExit;

import 'package:coursive/l10n/l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'study_canvas_ui_test.dart' show FixtureApi, open;

class _ViewportApi extends FixtureApi {
  _ViewportApi()
    : super(
        (StudyDocument()
              ..strokes.add(
                StudyStroke(
                  id: 'handwriting',
                  layer: 'main',
                  width: 2,
                  color: 0xff222222,
                  points: const [
                    InkPoint(Offset(31, 14), .4),
                    InkPoint(Offset(34, 18), .8),
                  ],
                ),
              ))
            .json(),
      );

  final attempts = <Map>[];
  bool offline = true;
  Completer<void>? firstWrite;

  @override
  Future<dynamic> saveCanvasViewport(String id, Map next) async {
    attempts.add(next);
    if (attempts.length == 1) await firstWrite?.future;
    if (offline) throw StateError('viewport unavailable');
    return super.saveCanvasViewport(id, next);
  }
}

void main() {
  testWidgets(
    'leaving retries a failed device view without rewriting shared ink',
    (t) async {
      final api = _ViewportApi();
      final shared = jsonEncode(api.doc);
      final canvas = (await open(t, api)).currentState!;
      await t.tap(find.byTooltip(l10n.studyCollapsePenBox));
      final firstExit = canvas.prepareToLeave();
      await t.pumpAndSettle();
      expect(find.text(l10n.studyViewportUnsaved), findsOneWidget);
      expect(find.text(l10n.studyExportRecovery), findsNothing);
      await t.tap(find.text(l10n.studyKeepEditing));
      await t.pumpAndSettle();
      expect(await firstExit, CanvasExit.stay);

      api.offline = false;
      expect(await canvas.prepareToLeave(), CanvasExit.saved);
      expect(api.viewport!['dock_state']['small'], true);
      expect(jsonEncode(api.doc), shared);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'a failed device view still saves edits made during exit and allows leaving',
    (t) async {
      final api = _ViewportApi()..firstWrite = Completer<void>();
      final originalStroke = api.doc['strokes'].single;
      final canvas = (await open(t, api)).currentState!;
      await t.tap(find.byTooltip(l10n.studyCollapsePenBox));
      final leaving = canvas.prepareToLeave();
      await t.pump();
      final doc = canvas.document!;
      doc.strokes.add(
        StudyStroke.fromJson({
          ...originalStroke as Map,
          'id': 'second-stroke',
          'gesture': 'second-stroke',
        }),
      );
      doc.changed();
      api.firstWrite!.complete();
      await t.pumpAndSettle();
      expect(find.text(l10n.studyViewportUnsaved), findsOneWidget);
      expect(api.doc['strokes'].first, originalStroke);
      expect(api.doc['strokes'].last['id'], 'second-stroke');
      await t.tap(find.text(l10n.studyDiscardAndLeave));
      await t.pumpAndSettle();
      expect(await leaving, CanvasExit.discard);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets('a newer view waits for the pending write and clears its error', (
    t,
  ) async {
    final api = _ViewportApi()..firstWrite = Completer<void>();
    final canvas = (await open(t, api)).currentState!;
    await t.tap(find.byTooltip(l10n.studyCollapsePenBox));
    final first = canvas.flush();
    await t.pump();
    await t.tap(find.byTooltip(l10n.studyExpandPenBox));
    final second = canvas.flush();
    await t.pump();
    expect(api.attempts, hasLength(1));
    api.offline = false;
    api.firstWrite!.completeError(StateError('first view failed'));
    await first;
    await second;
    await t.pump();
    expect(api.attempts, hasLength(2));
    expect(api.viewport!['dock_state']['small'], false);
    expect(find.byTooltip(l10n.studySaveFailed), findsNothing);
    expect(await canvas.prepareToLeave(), CanvasExit.saved);
    expect(api.attempts, hasLength(2));
    await t.pumpWidget(const SizedBox());
  });
}
