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
  final requests = <Completer<dynamic>>[];

  @override
  Future<dynamic> post(String path, [Object? body, Duration? timeout]) {
    expect(path, '/agent/discover');
    final reply = Completer<dynamic>();
    requests.add(reply);
    return reply.future;
  }
}

void main() {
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
