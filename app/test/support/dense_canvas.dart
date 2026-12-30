import 'dart:ui';

import 'package:coursive/features/study_canvas/model/study_document.dart';

StudyDocument dense() {
  final d = StudyDocument()
    ..camera = Offset.zero
    ..zoom = 1;
  for (int i = 0; i < 120; i++) {
    final x = 2400.0 * (i % 12), y = 1800.0 * (i ~/ 12);
    final type = i == 0 ? 'lecture' : const ['pdf', 'image', 'text'][i % 3];
    d.cards.add(
      StudyCard(
        id: 'c$i',
        type: type,
        layer: 'main',
        rect: Rect.fromLTWH(x + 50, y + 80, 400, 260),
        source: type == 'text' ? 'a.md' : '',
        text: 'Study notes',
        page: 1,
        pageCount: 4,
      ),
    );
  }
  for (int i = 0; i < 10000; i++) {
    final k = i ~/ 84,
        j = i % 84,
        x = 2400.0 * (k % 12) + 60 + j % 8 * 40,
        y = 1800.0 * (k ~/ 12) + 140 + j ~/ 8 * 12;
    d.strokes.add(
      StudyStroke(
        id: 's$i',
        layer: 'main',
        anchor: i % 2 == 0 ? 'c$k' : '',
        width: 2,
        color: 0xff000000,
        points: [
          for (int n = 0; n < 16; n++)
            InkPoint(Offset(x + n, y + ((n % 3) * .6)), .55),
        ],
      ),
    );
  }
  return d;
}
