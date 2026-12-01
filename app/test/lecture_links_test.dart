import 'package:coursive/core/deep_links.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'platform lecture links wait for the shell and retain timestamps',
    (tester) async {
      const links = MethodChannel('coursive/links');
      const window = MethodChannel('window_manager');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        links,
        (_) async => [
          'coursive-app://lecture/first?t=42',
          'https://example.invalid/lecture/ignored',
          'coursive-app://lecture/second',
        ],
      );
      messenger.setMockMethodCallHandler(window, (_) async => true);
      addTearDown(() {
        messenger.setMockMethodCallHandler(links, null);
        messenger.setMockMethodCallHandler(window, null);
      });
      await DeepLinks.start();
      final opened = <(String, int?)>[];
      await tester.pumpWidget(
        MaterialApp(navigatorKey: rootNavigatorKey, home: const SizedBox()),
      );
      DeepLinks.ready((_, id, seconds) => opened.add((id, seconds)));
      DeepLinks.ready((_, id, seconds) => opened.add((id, seconds)));
      expect(opened, [('first', 42), ('second', null)]);
      await tester.pump();
    },
  );
}
