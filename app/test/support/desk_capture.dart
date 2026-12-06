import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> loadDeskCaptureFonts(WidgetTester t) async {
  final path = Platform.environment['COURSIVE_BRIDGE_CAPTURE_FONT'];
  if (path == null) return;
  await t.runAsync(() async {
    final bytes = ByteData.sublistView(await File(path).readAsBytes());
    for (final family in ['Roboto', 'HarmonyOS Sans SC']) {
      await (FontLoader(family)..addFont(Future.value(bytes))).load();
    }
    final icons = await rootBundle.load('fonts/MaterialIcons-Regular.otf');
    await (FontLoader('MaterialIcons')..addFont(Future.value(icons))).load();
  });
}

Future<void> captureDeskWidget(
  WidgetTester t,
  GlobalKey boundary,
  String variable,
) async {
  final filename = Platform.environment[variable];
  if (filename == null) return;
  await t.runAsync(() async {
    final r =
        boundary.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final im = await r.toImage();
    final bytes = await im.toByteData(format: ui.ImageByteFormat.png);
    await File(filename).writeAsBytes(bytes!.buffer.asUint8List());
    im.dispose();
  });
}
