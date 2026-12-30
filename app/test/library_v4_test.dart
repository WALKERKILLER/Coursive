import 'dart:convert';
import 'dart:io';

import 'package:coursive/core/study_reference.dart';
import 'package:coursive/features/plugins/srs.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('v4 fixture has readable links, passages and review history', () {
    final data = jsonDecode(
      File('../daemon/internal/testfixture/v4/library.json').readAsStringSync(),
    );
    for (final link in data['links'] as Iterable<dynamic>) {
      expect(CoursiveRef.parse(link as String), isNotNull, reason: link as String?);
    }
    final memo = data['canvas']['objects'].firstWhere((dynamic c) => c['id'] == 'memo');
    final span = memo['sources'].first;
    expect(memo['text'].substring(span['start'], span['end']), span['quote']);
    expect(StudySrs.read(memo['srs'])?.json(), memo['srs']);
  });
}
