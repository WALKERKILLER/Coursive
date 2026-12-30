import 'dart:io';
import 'dart:ui' as ui;

import 'package:coursive/features/study_canvas/model/study_document.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

StudyDocument sheet() => StudyDocument()
  ..camera = Offset.zero
  ..zoom = 1;
StudyStroke stroke(
  String id, {
  double y = 350,
  String layer = 'main',
  String? gesture,
}) => StudyStroke(
  id: id,
  layer: layer,
  gesture: gesture,
  color: 0xff26354a,
  width: 3,
  points: [
    for (var x = 300; x <= 500; x += 4) InkPoint(Offset(x.toDouble(), y), .6),
  ],
);
Future<void> selectInk(WidgetTester t) async {
  await t.tap(find.byKey(const ValueKey('study-tool-region')));
  await t.pumpAndSettle();
  await t.tap(find.byTooltip('自由套索'));
  await t.pumpAndSettle();
  final origin = t.getTopLeft(find.byKey(const ValueKey('study-input')));
  final g = await t.startGesture(
    origin + const Offset(275, 320),
    kind: ui.PointerDeviceKind.stylus,
  );
  for (final p in [
    const Offset(530, 320),
    const Offset(530, 390),
    const Offset(275, 390),
    const Offset(275, 320),
  ]) {
    await g.moveTo(origin + p);
    await t.pump();
  }
  await g.up();
  await t.pumpAndSettle();
}

Future<void> saveReviewImage(
  WidgetTester t,
  GlobalKey capture,
  String name,
) async {
  final folder = Platform.environment['STUDY_REVIEW_IMAGES'];
  if (folder == null) return;
  final boundary =
      capture.currentContext!.findRenderObject() as RenderRepaintBoundary;
  final image = (await t.runAsync(() => boundary.toImage(pixelRatio: 1)))!;
  final bytes = (await t.runAsync(
    () => image.toByteData(format: ui.ImageByteFormat.png),
  ))!;
  await t.runAsync(
    () => File('$folder/$name.png').writeAsBytes(bytes.buffer.asUint8List()),
  );
  image.dispose();
}
