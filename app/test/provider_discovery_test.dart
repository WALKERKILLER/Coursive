import 'dart:async';

import 'package:coursive/core/app_state.dart';
import 'package:coursive/features/assistant/assistant_controller.dart';
import 'package:coursive/features/settings/provider_setup_page.dart';
import 'package:coursive/l10n/l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'support/assistant_models.dart' show FakeApi, FakeApp;

class _DiscoveryApi extends FakeApi {
  Map? saved;
  @override
  Future<dynamic> saveProvider(String id, Object body, {bool keyOnly=false}) async {
    saved=body as Map;return {'selected':{'provider':id,'model':'manual'}};
  }
  final requests = <Completer<dynamic>>[];

  @override
  Future<dynamic> discoverProvider(Object body) {
    final reply = Completer<dynamic>();
    requests.add(reply);
    return reply.future;
  }
}

void main() {
  testWidgets('provider save preserves automatic image capability and manual overrides', (t) async {
    final api=_DiscoveryApi(), app=FakeApp(api);
    final controller=AssistantController(app,ScreenContext(),PlayerHub());
    t.view.physicalSize=const Size(1000,1600);t.view.devicePixelRatio=1;addTearDown(t.view.reset);
    await t.pumpWidget(ChangeNotifierProvider.value(value:controller, child: MaterialApp(home:ProviderSetupPage.existing(
      provider:const {'id':'fixture','name':'Fixture','custom':true,'base_url':'https://local.invalid','models':[{'id':'manual'},{'id':'text','vision':false}]},
    ))));
    await t.tap(find.text(l10n.commonSave)); await t.pump();
    final rows=api.saved!['models'] as List;
    expect((rows.first as Map).containsKey('vision'), isFalse);
    expect(rows.last['vision'],isFalse);
    await t.tap(find.widgetWithText(InputChip,'manual')); await t.pumpAndSettle();
    await t.tap(find.text(l10n.workspaceEnabled)); await t.pumpAndSettle();
    await t.tap(find.text(l10n.commonSave)); await t.pump();
    expect(api.saved!['models'][0]['vision'],isTrue);
    await t.pumpWidget(const SizedBox());controller.dispose();app.dispose();
  });
  // Adapted from 59774b5 in #82.
  testWidgets(
    'changing the endpoint discards late model lists and leaving discards errors',
    (t) async {
      final api = _DiscoveryApi();
      final app = FakeApp(api);
      final controller = AssistantController(app, ScreenContext(), PlayerHub());
      t.view.physicalSize = const Size(1000, 1600);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        ChangeNotifierProvider.value(
          value: controller,
          child: MaterialApp(
            home: ProviderSetupPage.existing(
              provider: const {
                'id': 'fixture',
                'name': 'Fixture',
                'custom': true,
                'base_url': 'https://one.invalid',
              },
            ),
          ),
        ),
      );
      expect(find.text(l10n.providerFromCatalog), findsNothing);
      final fetch = find.text(l10n.providerFetchModels);
      await t.tap(fetch);
      await t.pump();
      await t.enterText(
        find.widgetWithText(TextField, 'Base URL'),
        'https://two.invalid',
      );
      await t.pump();
      await t.tap(fetch);
      await t.pump();
      expect(api.requests, hasLength(2));
      api.requests[1].complete({
        'models': [
          {'id': 'second-model'},
        ],
      });
      await t.pumpAndSettle();
      api.requests.first.complete({
        'models': [
          {'id': 'stale-model'},
        ],
      });
      await t.pumpAndSettle();
      expect(find.text('second-model'), findsOneWidget);
      expect(find.text('stale-model'), findsNothing);
      await t.tap(fetch);
      await t.pump();
      await t.pumpWidget(const SizedBox());
      api.requests.last.completeError(StateError('late response'));
      await t.pump();
      expect(t.takeException(), isNull);
      controller.dispose();
      app.dispose();
    },
  );
}
