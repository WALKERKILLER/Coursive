import 'dart:convert';
import 'dart:typed_data';

import '../lib/features/study_canvas/study_document.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'study_canvas_ui_test.dart' as fixture;

class _ClipboardApi extends fixture.FixtureApi {
  _ClipboardApi() : super(StudyDocument().json());
  List<int>? uploaded;

  @override
  Future<dynamic> importStudyAsset(
    String lecture, String name, Stream<List<int>> data, int length,
  ) async {
    uploaded = await data.single;
    return {'objects': [
      StudyCard(id: 'photo', type: 'image', layer: 'main', title: name,
        rect: const Rect.fromLTWH(0, 0, 150, 100)).json(),
    ]};
  }
}

void main() {
  testWidgets('Paste from the canvas menu imports image bytes as an image card', (t) async {
    final api = _ClipboardApi();
    final Uint8List image = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+j8l8AAAAASUVORK5CYII=');
    final board = await fixture.open(t, api, clipboardImage: () async => image);
    await t.tap(find.byTooltip('画布菜单'));
    await t.pumpAndSettle();
    await t.tap(find.text('粘贴').last);
    await t.pumpAndSettle();
    final card = board.currentState!.document!.cards.single;
    expect(card.type, 'image');
    expect(card.title, endsWith('.png'));
    expect(api.uploaded, image);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });
}
