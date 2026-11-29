import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';

import '../lib/features/study_canvas/study_document.dart';

void main() {
  test(
    'canvas fixture keeps shared geometry, address units and entity IDs',
    () {
      final fixture = File('../docs/specs/fixtures/canvas-schema.json');
      final document = StudyDocument.fromJson(
        jsonDecode(fixture.readAsStringSync()) as Map,
      );
      addTearDown(document.dispose);

      final card = document.cards.first;
      expect(card.id, 'slide');
      expect(card.rect, const Rect.fromLTWH(41.5, -2, 600, 370));
      expect(card.rotation, 0.2);
      expect(
        card.sources.first.region,
        const Rect.fromLTWH(0.2, 0.1, 0.5, 0.3),
      );
      expect(
        card.text.substring(card.sources.first.start, card.sources.first.end),
        '😀',
      );
      expect(card.sources.last.timeStartMs, 1250);
      expect(card.sources.last.timeEndMs, 2100);

      final data = document.json(includeView: false);
      expect(data.containsKey('camera'), isFalse);
      expect(data.containsKey('selection'), isFalse);
      expect(data.containsKey('drag_preview'), isFalse);
      final link = (data['connections'] as List).single as Map;
      expect(link['id'], 'link');
      expect(link['from_edge'], 'right');
      expect(link['to_edge'], 'left');

      final stroke = (data['strokes'] as List).single as Map;
      expect(stroke['id'], 'pen-1');
      expect(stroke['gesture'], 'gesture-1');
      expect(stroke['points'], [
        [20, 30, .2],
        [22.1, 31, .9],
      ]);
    },
  );
}
