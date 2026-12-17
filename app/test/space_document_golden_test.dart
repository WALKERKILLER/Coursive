import 'dart:convert';
import 'dart:io';

import 'package:coursive/features/study_canvas/study_document.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

StudyDocument _document() {
  final d = StudyDocument();
  d.cards.addAll([
    StudyCard(
      id: 'excerpt',
      type: 'text',
      layer: 'main',
      rect: const Rect.fromLTWH(18, 20, 250, 160),
      title: 'Excerpt',
      format: 'markdown',
      text: 'A😀B',
      blocks: [
        StudyBlock(
          type: 'table',
          columns: ['A', 'B'],
          rows: [
            ['1', '2'],
          ],
        ),
      ],
      rotation: .3,
    ),
    StudyCard(
      id: 'reply',
      type: 'conversation',
      layer: 'main',
      rect: const Rect.fromLTWH(400, 170, 300, 190),
      conversationId: 'thread-42',
      sources: [
        StudyAnchor(
          id: 'e',
          objectId: 'excerpt',
          kind: 'exact_text',
          start: 1,
          end: 3,
          quote: '😀',
          workspaceId: 'opaque/42',
          fingerprint: 'v1',
        ),
      ],
    ),
  ]);
  d.strokes.add(
    StudyStroke(
      id: 'ink',
      layer: 'main',
      width: 3.25,
      color: 0xff3466aa,
      anchor: 'excerpt',
      points: const [
        InkPoint(Offset(42, 32), .15),
        InkPoint(Offset(84, 56), .9),
      ],
    ),
  );
  d.connections.add(
    StudyConnection('reference', 'excerpt', 'reply', 'Citation'),
  );
  return d;
}

void main() {
  test('card geometry, text ranges, reference edges and pressure retain the pre-split wire format', () {
    final d = _document();
    final current = jsonEncode(d.json());
    final golden = File('test/goldens/space_document.json');
    final expected = golden.readAsStringSync().trim();
    expect(current, expected);
    expect(
      jsonEncode(StudyDocument.fromJson(jsonDecode(expected)).json()),
      expected,
    );
    d.dispose();
  });
}
