import 'package:coursive/features/plugins/plugin_gallery.dart';
import 'package:coursive/l10n/l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'offline examples cover all eight types without an install path',
    (t) async {
      final rows = await loadPluginExamples();
      expect(
        rows.map((r) => r['kind']).toSet(),
        galleryCategories.keys.toSet(),
      );
      expect(galleryCategories.length, 8);
      expect(
        rows.map((e) => e['id']),
        containsAll([
          'fudan',
          'tongji',
          'coursive-bilibili',
          'coursive-flashcards',
          'coursive-dictionary',
          'socratic',
        ]),
      );
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: PluginGallery(
                query: '',
                installed: const {},
                verified: const {},
                includeIndex: false,
                onIndex: (_) {},
                refresh: () async {},
                install: (_, _) async => fail('preview installation'),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      for (final row in rows) {
        final example = find.byKey(ValueKey('example/${row["id"]}'));
        await t.ensureVisible(example);
        await t.pumpAndSettle();
        await t.tap(example);
        await t.pumpAndSettle();
        expect(find.text(l10n.galleryEntry), findsOneWidget);
        expect(find.text(l10n.galleryBefore), findsOneWidget);
        expect(find.text(l10n.galleryAfter), findsOneWidget);
        expect(find.text(l10n.pluginsPermissions), findsOneWidget);
        expect(find.text(l10n.galleryTree), findsOneWidget);
        expect(find.text(l10n.galleryConfig), findsOneWidget);
        expect(find.text(l10n.commonInstall), findsNothing);
        Navigator.of(t.element(find.byType(AlertDialog))).pop();
        await t.pumpAndSettle();
      }
    },
  );
  testWidgets(
    'host and source identities remain separate on unsupported devices',
    (t) async {
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: PluginGallery(
                query: 'fudan',
                installed: const {'host/fudan'},
                verified: const {
                  'source/fudan': {'available': false},
                },
                includeIndex: true,
                onIndex: (_) {},
                refresh: () async {},
                install: (_, _) async => fail('unsupported'),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.textContaining(l10n.galleryUnsupported), findsOneWidget);
      expect(find.textContaining(l10n.commonInstalled), findsNothing);
    },
  );
}
