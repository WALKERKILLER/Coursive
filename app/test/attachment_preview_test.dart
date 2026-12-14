import 'dart:convert';

import 'package:coursive/core/api.dart';
import 'package:coursive/core/chat_core.dart';
import 'package:coursive/features/assistant/attachment_composer.dart';
import 'package:coursive/features/assistant/attachment_preview.dart';
import 'package:coursive/l10n/l10n.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FilesApi extends Api {
  FilesApi() : super('http://127.0.0.1:0', '');
  bool missing = false;
  List draft = [];
  final data = <String>[];
  @override
  Future<dynamic> upload(
    String path,
    Map<String, String> query,
    Stream<List<int>> bytes,
    int length,
  ) async {
    expect(path, '/api/attachments');
    data.add(utf8.decode(await bytes.expand((v) => v).toList()));
    return {
      'source': query.containsKey('canvas') ? 'canvas' : 'chat',
      'name': query['name'],
      'size': length,
      'sha256': '${data.length}' * 64,
    };
  }

  @override
  Future<dynamic> get(String path, [Map<String, String>? query]) async => draft;
  @override
  Future<dynamic> post(String path, [Object? body, Duration? timeout]) async {
    final req = body as Map;
    if (path.endsWith('draft')) return draft = req['files'];
    if (missing) throw StateError('not here yet');
    return {
      'image': 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      'page': {'count': 2, 'text': 'page ${req["page"]}'},
    };
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final canvas in [null, 'nb:test']) {
    testWidgets(
      'paste files, preview read only and recover drafts in $canvas',
      (t) async {
        final api = FilesApi(),
            core = ChatCoreController(),
            input = TextEditingController();
        await t.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AttachmentComposer(
                api: api,
                core: core,
                thread: 'chat',
                canvas: canvas,
                input: input,
                clipboardFiles: () async => [
                  for (final name in ['lesson.pdf', 'photo.png'])
                    XFile.fromData(utf8.encode(name), path: name),
                ],
                child: Column(
                  children: [
                    const AttachmentTray(),
                    TextField(controller: input),
                  ],
                ),
              ),
            ),
          ),
        );
        await t.tap(find.byType(TextField));
        await t.pump();
        await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await t.sendKeyEvent(LogicalKeyboardKey.keyV);
        await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await t.pumpAndSettle();
        expect(api.data, ['lesson.pdf', 'photo.png']);
        expect(core.files.first['source'], canvas == null ? 'chat' : 'canvas');
        final reopened = ChatCoreController();
        await reopened.bindFiles(api, 'chat');
        expect(reopened.files, core.files);
        api.missing = true;
        await t.tap(find.text('lesson.pdf'));
        await t.pumpAndSettle();
        expect(find.byType(AttachmentPreview), findsOneWidget);
        api.missing = false;
        await t.tap(find.textContaining(l10n.attMissing));
        await t.pumpAndSettle();
        expect(find.byType(InteractiveViewer), findsOneWidget);
        await t.tap(find.byTooltip(l10n.attNext));
        await t.pumpAndSettle();
        expect(find.text('2 / 2'), findsOneWidget);
        await t.tap(find.byTooltip(l10n.studyPaperText));
        await t.pumpAndSettle();
        expect(find.text('page 2'), findsOneWidget);
        expect(find.text(l10n.studyExcerpt), findsNothing);
        expect(find.text(l10n.studyHandoutAside), findsNothing);
        await t.pumpWidget(const SizedBox());
        input.dispose();
      },
    );
  }
}
