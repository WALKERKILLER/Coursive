import 'dart:convert';
import 'dart:typed_data';

import 'package:coursive/features/study_canvas/study_document.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'study_canvas_ui_test.dart' as fixture;

class _ClipboardApi extends fixture.FixtureApi {
  _ClipboardApi() : super(StudyDocument().json());
  List<int>? uploaded;
  final names = <String>[];

  @override
  Future<dynamic> importCanvasAsset(
    String lecture, String name, Stream<List<int>> data, int length,
  ) async {
    names.add(name);
    uploaded = await data.single;
    return {'objects': [
      StudyCard(id: 'photo-${names.length}', type: 'image', layer: 'main', title: name,
        rect: const Rect.fromLTWH(0, 0, 150, 100)).json(),
    ]};
  }
}

void main() {
  testWidgets('dropping multiple files places their cards at the drop point in order', (t) async {
    final api = _ClipboardApi();
    final board = await fixture.open(t, api);
    final doc = board.currentState!.document!;
    const position = Offset(380, 290);
    final world = (position - doc.camera) / doc.zoom;
    final drop = t.widget<DropTarget>(find.byType(DropTarget));
    expect(drop.enable, isTrue);
    drop.onDragDone!(DropDoneDetails(
      files: [
        for (final name in ['first.png', 'second.png'])
          DropItemFile.fromData(Uint8List.fromList([1, 2, 3]), path: name),
      ],
      localPosition: position, globalPosition: position,
    ));
    await t.pumpAndSettle();
    expect(api.names, ['first.png', 'second.png']);
    expect(doc.cards.map((c) => c.title), api.names);
    expect(doc.cards.first.rect.topLeft, world - const Offset(160, 60));
    expect(doc.cards.last.rect.top, greaterThan(doc.cards.first.rect.bottom));
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });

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
