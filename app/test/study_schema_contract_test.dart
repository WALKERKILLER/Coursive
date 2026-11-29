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

  test(
    'legacy generated cards and receipts survive a normal edit and undo',
    () {
      final fixture = File('../docs/specs/fixtures/canvas-schema.json');
      final payload = jsonDecode(fixture.readAsStringSync()) as Map;
      payload['applied_runs'] = ['legacy-run'];
      (payload['objects'] as List).add({
        'id': 'legacy-practice',
        'type': 'practice',
        'layer': 'main',
        'x': 30,
        'y': 520,
        'w': 360,
        'h': 180,
        'title': '复习题',
        'generation': 'legacy-run',
        'blocks': [
          {'type': 'exercise', 'text': '问题', 'answer': '答案与解释'},
        ],
        'responses': {'0': '学生原答'},
        'sources': [
          {
            'id': 'legacy-source',
            'kind': 'pdf',
            'object_id': 'slide',
            'page': 3,
          },
        ],
      });
      final document = StudyDocument.fromJson(payload);
      addTearDown(document.dispose);
      document.checkpoint();
      document.cards.last.title = '复习题 · 修改后';
      document.changed();
      document.undo();
      expect(document.cards.last.title, '复习题');
      document.redo();

      final saved = document.json(includeView: false);
      expect(saved['applied_runs'], ['legacy-run']);
      final reopened = StudyDocument.fromJson(saved);
      addTearDown(reopened.dispose);
      final card = reopened.cards.last;
      expect(card.title, '复习题 · 修改后');
      expect(card.blocks.single.answer, '答案与解释');
      expect(card.responses, {'0': '学生原答'});
      expect(card.sources.single.page, 3);
    },
  );
}
