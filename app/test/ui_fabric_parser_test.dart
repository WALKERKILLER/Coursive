import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:coursive/widgets/md_reader.dart';
import 'package:coursive/widgets/ui_fabric/fabric_parser.dart';
import 'package:coursive/widgets/ui_fabric/fabric_state.dart';

void main() {
  final cases = jsonDecode(
    File('../docs/specs/fixtures/ui-fabric/cases.json').readAsStringSync(),
  ) as List;
  for (final c in cases) {
    test('golden ${c['name']}', () {
      expect([
        for (final b in fabricBlocks(c['markdown']))
          {
            'kind': b.kind,
            'closed': b.closed,
            'fallback': b.fallback,
            'fields': [
              for (final f in b.fields) [f.$1, f.$2],
            ],
          },
      ], c['blocks']);
    });
  }
  test('section order cannot reset budget or change raw offsets', () {
    final text = List.generate(
      6,
      (i) => '# 🌍 $i\n```ui:steps\n$i\n```\n',
    ).join();
    final doc = MdDoc(text);
    for (final i in [5, 0, 4, 2]) {
      final b = fabricBlocks(
        doc.sections[i],
        preceding: doc.fabricPrefix[i],
      ).single;
      expect(b.fallback, i >= 4);
      expect(
        text.substring(doc.starts[i] + b.start, doc.starts[i] + b.end),
        b.source,
      );
    }
  });
  test('same stream inherits state through close, unrelated turns do not', () {
    final store = UiFabricSessionStore();
    const base = '```ui:steps\n1. done\n';
    final b = fabricBlocks(base).single;
    store.bind('a', b);
    store.write('a', b.hash, 'step', '1');
    final next = fabricBlocks('${base}2. two\n```').single;
    store.bind('a', next);
    expect(store.snapshot('a', next.hash)['step'], '1');
    expect(store.snapshot('b', next.hash), isEmpty);
  });
}
