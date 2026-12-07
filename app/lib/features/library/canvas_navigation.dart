import 'package:flutter/material.dart';

import '../player/player_page.dart';
import 'notebooks.dart';

/// Opens a canvas listed by /api/canvases.
Future<void> openCanvasSummary(
  BuildContext context,
  Map canvas, {
  String? initialCardId,
}) async {
  final id = canvas['id'] as String;
  if (id.startsWith('lec:')) {
    await Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute(
        builder: (_) => PlayerPage(
          lectureId: id.substring(4),
          startInCanvas: true,
          canvasCardId: initialCardId,
        ),
      ),
    );
    return;
  }
  await openNotebook(
    context,
    id,
    canvas['title'] as String? ?? '',
    initialCardId: initialCardId,
  );
}
