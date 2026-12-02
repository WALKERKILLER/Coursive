import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:coursive/core/app_state.dart';
import 'package:coursive/core/daemon_service.dart';
import 'package:coursive/core/plugins.dart';
import 'package:coursive/features/study_canvas/study_document.dart';
import 'package:coursive/features/study_canvas/study_live_card.dart';
import 'package:coursive/l10n/l10n.dart';

class _Store extends PluginStore {
  _Store() : super(AppState(DaemonService()));
  void enabled(bool enabled) {
    installed = [
      {'id': 'socratic', 'state': enabled ? 'enabled' : 'disabled'},
    ];
    notifyListeners();
  }
}

void main() {
  testWidgets('a disabled widget retains state and an actionable L0 anchor', (
    t,
  ) async {
    final store = _Store()..enabled(true);
    final source = StudyAnchor(
      id: 'raw',
      objectId: 'source',
      kind: 'text',
      quote: 'Original excerpt',
    );
    final card = StudyCard(
      id: 'widget',
      type: 'widget',
      layer: 'main',
      rect: const Rect.fromLTWH(0, 0, 320, 200),
      widget: {
        'plugin_id': 'socratic',
        'object_type': 'flashcard',
        'fallback': {'summary': 'Static summary'},
        'state': <String,dynamic>{
          'question': 'Question',
          'answer': 'Answer',
          'revealed': false,
        },
      },
      sources: [source],
    );
    StudyAnchor? located;
    await t.pumpWidget(
      ChangeNotifierProvider<PluginStore>.value(
        value: store,
        child: MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, update) => StudyLiveCard(
                card: card,
                canvas: 'canvas',
                locate: (a) => located = a,
                stateChanged: (p) =>
                    update(() => (card.widget!['state'] as Map).addAll(p)),
              ),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text(l10n.canvasShowAnswer));
    await t.pump();
    expect(find.text('Answer'), findsOneWidget);
    store.enabled(false);
    await t.pump();
    expect(find.text('Static summary'), findsOneWidget);
    await t.tap(find.text('Original excerpt'));
    expect(located, same(source));
    store.enabled(true);
    await t.pump();
    expect(find.text('Answer'), findsOneWidget);
  });
}
