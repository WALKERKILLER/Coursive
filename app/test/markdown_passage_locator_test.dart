import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:coursive/features/study_canvas/model/markdown_passage_locator.dart';

void main() {
  const header = '---\nschema: coursive/note@1\n---\n';
  const body =
      '- **进程😀** *读* `值` [引用](file) [01:20] 结束\n- **process** and process';
  const source = header + body;
  final revision = PassageRevision(source);
  const runs = [
    '•',
    '进程😀',
    ' ',
    '读',
    ' ',
    '值',
    ' ',
    '引用',
    ' ',
    '01:20',
    ' 结束',
    '•',
    'process',
    ' and process',
  ];
  final map = MarkdownPassageLocator(
    revision: revision,
    body: body,
    base: header.length,
    isReaderSection: false,
    runs: runs,
  );
  const none = (start: 0, end: 0);
  test('frontmatter and inline runs map both ways in UTF-16', () {
    final visible = (start: 1, end: map.display.indexOf('结束') + 2);
    final raw = map.toSource(
      visible,
      map.display.substring(visible.start, visible.end),
    )!;
    expect(
      source.substring(raw.start, raw.end),
      '进程😀** *读* `值` [引用](file) [01:20] 结束',
    );
    expect(
      map.toRendered(
        saved: raw,
        quote: source.substring(raw.start, raw.end),
        fingerprint: sha256.convert(utf8.encode(source)).toString(),
      ),
      visible,
    );
    final emoji = map.display.indexOf('😀');
    expect(
      map.toSource((start: emoji, end: emoji + 1), map.display[emoji]),
      isNull,
    );
  });
  test(
    'repeated words require a verified range or a whole-card rendered locator',
    () {
      for (final start in [
        map.display.indexOf('process'),
        map.display.lastIndexOf('process'),
      ]) {
        final rendered = (start: start, end: start + 7);
        final raw = map.toSource(rendered, 'process')!;
        expect(
          raw.start,
          start == map.display.indexOf('process')
              ? source.indexOf('process')
              : source.lastIndexOf('process'),
        );
        expect(
          map.toRendered(saved: raw, quote: 'process', fingerprint: ''),
          rendered,
        );
        expect(
          map.toRendered(
            saved: none,
            quote: 'process',
            fingerprint: revision.hash,
            rendered: rendered,
          ),
          rendered,
        );
      }
      expect(
        map.toRendered(
          saved: none,
          quote: 'process',
          fingerprint: revision.hash,
        ),
        isNull,
      );
      expect(
        map.toRendered(saved: none, quote: '结束', fingerprint: ''),
        isNotNull,
      );
      expect(
        map.toRendered(saved: (start: 1, end: 3), quote: '结束', fingerprint: ''),
        isNull,
      );
      expect(
        map.toRendered(saved: none, quote: '结束', fingerprint: 'stale'),
        isNull,
      );
    },
  );
  test('an edit translates only a verified unchanged prefix or suffix', () {
    final at = source.lastIndexOf('process');
    final edit = MarkdownPassageEdit(source, '追加\n$source');
    expect(edit.move((start: at, end: at + 7), 'process', revision.hash), (
      start: at + 3,
      end: at + 10,
    ));
    expect(edit.move((start: at, end: at + 7), 'process', 'old'), isNull);
  });
  test(
    'inline math placeholders keep later offsets aligned, map cross-math spans, and scope reader sections',
    () {
      const mathSource =
          '# 注意力\n\n缩放 \$\\sqrt{d_k}\$ 稳定梯度，后续 \$x+y\$ 与多头注意力保持对齐';
      final mathRev = PassageRevision(mathSource);
      final mathMap = MarkdownPassageLocator(
        revision: mathRev,
        body: mathSource,
        base: 0,
        isReaderSection: false,
        runs: const [
          '注意力',
          '缩放 ',
          '\uFFFC\uFFFC\uFFFC\uFFFC',
          ' 稳定梯度，后续 ',
          '\uFFFC\uFFFC\uFFFC',
          ' 与多头注意力保持对齐',
        ],
        mathSources: const [null, null, r'\sqrt{d_k}', null, 'x+y', null],
      );
      final afterStart = mathMap.display.indexOf('多头注意力');
      final afterRaw = mathMap.toSource(
        (start: afterStart, end: afterStart + 5),
        '多头注意力',
      )!;
      expect(mathSource.substring(afterRaw.start, afterRaw.end), '多头注意力');

      final crossStart = mathMap.display.indexOf('缩放 ');
      final crossEnd = mathMap.display.indexOf('稳定梯度') + 4;
      final crossRaw = mathMap.toSource(
        (start: crossStart, end: crossEnd),
        '缩放 \$\\sqrt{d_k}\$ 稳定梯度',
      )!;
      expect(
        mathMap.toSource(
          (start: crossStart, end: crossEnd),
          '缩放 \$\\sqrt{d}\$ 稳定梯度',
        ),
        isNull,
      );
      final xyStart = mathMap.display.indexOf('后续 ') + 3;
      expect(
        mathMap.toRendered(
          saved: none,
          quote: '\$x\$',
          fingerprint: mathRev.hash,
          rendered: (start: xyStart, end: xyStart + 3),
        ),
        isNull,
      );
      expect(
        mathMap.toRendered(
          saved: none,
          quote: '\$\\sqrt{d_k}\$',
          fingerprint: mathRev.hash,
          rendered: (start: xyStart, end: xyStart + 3),
        ),
        isNull,
      );
      expect(
        mathMap.toRendered(
          saved: none,
          quote: '额外文字\$x+y\$',
          fingerprint: mathRev.hash,
          rendered: (start: xyStart, end: xyStart + 3),
        ),
        isNull,
      );
      expect(
        mathMap.toRendered(
          saved: none,
          quote: '\$x+y\$',
          fingerprint: mathRev.hash,
          rendered: (start: xyStart, end: xyStart + 3),
        ),
        (start: xyStart, end: xyStart + 3),
      );
      expect(
        mathSource.substring(crossRaw.start, crossRaw.end),
        '缩放 \$\\sqrt{d_k}\$ 稳定梯度',
      );
      expect(
        mathMap.toRendered(
          saved: crossRaw,
          quote: '缩放 \$\\sqrt{d_k}\$ 稳定梯度',
          fingerprint: mathRev.hash,
        ),
        (start: crossStart, end: crossEnd),
      );

      final secMap = MarkdownPassageLocator(
        revision: mathRev,
        body: '缩放 \$\\sqrt{d_k}\$ 稳定梯度',
        base: 7,
        isReaderSection: true,
        runs: const ['缩放 ', '\uFFFC\uFFFC\uFFFC\uFFFC', ' 稳定梯度'],
        mathSources: const [null, r'\sqrt{d_k}', null],
      );
      final fullSec = (start: 0, end: secMap.display.length);
      expect(
        secMap.toRendered(
          saved: none,
          quote: '缩放 \$\\sqrt{d_k}\$ 稳定梯度',
          fingerprint: 'source-${mathRev.hash}',
          rendered: fullSec,
          readerSectionOffset: 7,
          currentSectionOffset: 7,
        ),
        fullSec,
      );
      expect(
        secMap.toRendered(
          saved: none,
          quote: '缩放 额外文字\$\\sqrt{d_k}\$ 稳定梯度',
          fingerprint: 'source-${mathRev.hash}',
          rendered: fullSec,
          readerSectionOffset: 7,
          currentSectionOffset: 7,
        ),
        isNull,
      );
      expect(
        secMap.toRendered(
          saved: none,
          quote: '缩放 \$\\sqrt{d}\$ 稳定梯度',
          fingerprint: 'source-${mathRev.hash}',
          rendered: fullSec,
          readerSectionOffset: 7,
          currentSectionOffset: 7,
        ),
        isNull,
      );
      expect(markdownReaderSectionOffset('md-s7-3-7'), 7);
      expect(markdownBlockIndex('md-s7-3-7'), -1);
      expect(
        secMap.toRendered(
          saved: none,
          quote: '\$\\sqrt{d_k}\$',
          fingerprint: 'source-${mathRev.hash}',
          rendered: (start: 3, end: 7),
          readerSectionOffset: 7,
          currentSectionOffset: 7,
        ),
        (start: 3, end: 7),
      );
      expect(
        secMap.toRendered(
          saved: none,
          quote: '\$\\sqrt{d_k}\$',
          fingerprint: 'source-${mathRev.hash}',
          rendered: (start: 3, end: 7),
          readerSectionOffset: 7,
          currentSectionOffset: 42,
        ),
        isNull,
      );
      expect(
        secMap.toRendered(
          saved: none,
          quote: '\$\\beta\$',
          fingerprint: 'source-${mathRev.hash}',
          rendered: (start: 3, end: 7),
          readerSectionOffset: 7,
          currentSectionOffset: 7,
        ),
        isNull,
      );
    },
  );
}
