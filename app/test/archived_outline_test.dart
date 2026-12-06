import 'dart:convert';
import 'dart:io';

import 'package:coursive/features/study_canvas/outline_document.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('archived outline keeps its section order and text', () async {
    final fixture = jsonDecode(await File('../daemon/internal/library/testdata/outline-turn-result.json').readAsString());
    final text = archivedOutlineText({'result': fixture})!;
    expect(text, contains('缓存未命中时要从主存读取'));
    expect(text.indexOf('## 缓存失效'), lessThan(text.indexOf('## 课堂补充')));
    expect(archivedOutlineText({'answer': 'plain'}), isNull);
    expect(outlineNoteHash('a'), 'af63dc4c8601ec8c');
  });
}
