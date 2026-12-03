import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';

import 'package:coursive/features/study_canvas/study_document.dart';
import 'package:coursive/features/study_canvas/study_transform.dart';

void main() {
  test('saved anchored points follow a quarter turn and free rotation in world space', () {
    final output = <Map<String, dynamic>>[];
    for (final angle in [math.pi / 2, .623]) {
      final doc = StudyDocument();
      final card = StudyCard(
        id: 'ai',
        type: 'markdown',
        layer: 'main',
        rect: const Rect.fromLTWH(100, 60, 320, 180),
      );
      doc.cards.add(card);
      doc.strokes.add(
        StudyStroke(
          id: 'human',
          layer: 'main',
          anchor: 'ai',
          page: 2,
          gesture: 'gesture',
          color: 0xff345678,
          width: 2.75,
          points: [
            const InkPoint(Offset(128, 96), .21),
            const InkPoint(Offset(159, 126), .75),
            const InkPoint(Offset(163, 137), .375),
          ],
        ),
      );
      final session = StudyTransformSession(
        doc,
        {'ai'},
        {'human'},
        pivot: card.rect.center,
      );
      session.preview(angle: angle);
      expect(session.commit(), isTrue);
      final reopened = StudyDocument.fromJson(doc.json());
      output.add({
        'rotation': reopened.cards.single.rotation,
        'stroke': reopened.strokes.single.json(),
      });
    }
    final file = File(
      '../daemon/internal/library/testdata/flutter-rotated-ink.json',
    );
    final fixtures = jsonDecode(file.readAsStringSync()) as List;
    for (var i = 0; i < fixtures.length; i++) {
      final saved = fixtures[i]['stroke'];
      expect(output[i]['rotation'], closeTo(fixtures[i]['rotation'], 1e-12));
      final points = (output[i]['stroke'] as Map)['points'] as List;
      expect(points.length, saved['points'].length);
      for (var j = 0; j < points.length; j++) {
        expect(points[j][0], closeTo(saved['points'][j][0], 1e-10));
        expect(points[j][1], closeTo(saved['points'][j][1], 1e-10));
        expect(points[j][2], saved['points'][j][2]);
      }
    }
  });
}
