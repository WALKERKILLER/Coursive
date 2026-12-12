import 'dart:convert';

import 'package:coursive/core/api.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'dense_canvas_test.dart' show dense;

// Use the same scene, warmups and sample count for both encoders.
// Dispatch includes detaching the document and the isolate handoff.
void main() {
  test('dense save dispatch and completion preserve the entire wire payload', () async {
    final d = dense(), api = Api('http://127.0.0.1:9', 'local');
    final sync = <int>[], dispatch = <int>[], worker = <int>[];
    for (int i = 0; i < 16; i++) {
      final clock = Stopwatch()..start();
      final expected = jsonEncode(d.json(includeView: false));
      if (i >= 3) sync.add(clock.elapsedMicroseconds);
      clock.reset();
      final pending = api.encodeCanvasText(d.saveSnapshot());
      if (i >= 3) dispatch.add(clock.elapsedMicroseconds);
      final data = await pending;
      if (i >= 3) worker.add(clock.elapsedMicroseconds);
      expect(data, expected);
    }
    for (final (name, samples) in [
      ('synchronous', sync),
      ('dispatch', dispatch),
      ('end-to-end', worker),
    ]) {
      samples.sort();
      debugPrint(
        'SAVE $name mean_us=${samples.reduce((a, b) => a + b) / samples.length} p95_us=${samples[(samples.length * .95).ceil() - 1]} p99_us=${samples[(samples.length * .99).ceil() - 1]}',
      );
    }
    d.dispose();
  });
}
