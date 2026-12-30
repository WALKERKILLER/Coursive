import 'dart:async';
import 'dart:convert';
import 'dart:ui';

import 'package:coursive/features/study_canvas/model/study_document.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/study_canvas.dart';

DelayedCanvasSaveApi _api() {
  final d = StudyDocument()
    ..cards.add(
      StudyCard(
        id: 'a',
        type: 'text',
        layer: 'main',
        rect: const Rect.fromLTWH(250, 220, 380, 260),
      ),
    );
  final api = DelayedCanvasSaveApi(d.json());
  d.dispose();
  addTearDown(api.syncEvents.close);
  return api;
}

void main() {
  testWidgets('app exit waits for the edit made during an in-flight save', (
    t,
  ) async {
    final api = _api();
    final key = await open(t, api);
    final state = key.currentState!, d = state.document!;
    d.cards.single.text = 'first';
    d.changed();
    final write = api.nextWrite = Completer<void>();
    final saving = state.flush(commitEditor: false);
    await t.pump();
    d.cards.single.text = 'last';
    d.changed();
    final reply = api.nextReply = Completer<void>();
    AppExitResponse? result;
    final exit = t.binding.handleRequestAppExit().then((r) => result = r);
    await t.pump();
    expect(api.saveAttempts, 1);
    expect(result, isNull);
    write.complete();
    await t.pump();
    expect(api.saveAttempts, 2);
    expect(d.revision, 1);
    expect(state.settled, isFalse);
    expect(api.doc['revision'], 2);
    expect(api.doc['objects'].single['text'], 'last');
    expect(result, isNull);
    reply.complete();
    await t.pumpAndSettle();
    expect(await saving, isTrue);
    expect(await exit, AppExitResponse.exit);
    expect((d.revision, d.baseHash), (2, 'saved-2'));
    expect(state.settled, isTrue);
    expect(api.saveAttempts, 2);
    await close(t);
  });

  testWidgets('app exit requires a successful save or a usable local draft', (
    t,
  ) async {
    final api = _api();
    final key = await open(t, api);
    final d = key.currentState!.document!;
    api.offline = true;
    final card = d.cards.single;
    final frame = card.rect;
    card.rect = Rect.fromLTWH(double.nan, 0, 1, 1);
    d.changed();
    expect(await t.binding.handleRequestAppExit(), AppExitResponse.cancel);
    card.rect = frame;
    card.text = 'local';
    d.changed();
    expect(await t.binding.handleRequestAppExit(), AppExitResponse.exit);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('study-draft-fixture'), contains('local'));
    await close(t);
  });

  testWidgets('forced disposal checkpoints the tail before a late reply', (
    t,
  ) async {
    final api = _api();
    final key = await open(t, api);
    final d = key.currentState!.document!;
    d.cards.single.text = 'sent';
    d.changed();
    final reply = api.nextReply = Completer<void>();
    final saving = key.currentState!.flush(commitEditor: false);
    await t.pump();
    expect(api.doc['objects'].single['text'], 'sent');
    d.cards.single.text = 'tail';
    d.changed();
    await close(t);
    final prefs = await SharedPreferences.getInstance();
    final draft = prefs.getString('study-draft-fixture')!;
    expect(jsonDecode(draft)['objects'].single['text'], 'tail');
    reply.complete();
    expect(await saving, isFalse);
    expect(prefs.getString('study-draft-fixture'), draft);
  });
}
