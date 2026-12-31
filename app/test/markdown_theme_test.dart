import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:coursive/features/export/markdown_paper.dart';
import 'package:coursive/features/study_canvas/model/study_card.dart';
import 'package:coursive/theme/markdown_theme.dart';
import 'package:coursive/widgets/coursive_markdown.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

const _document = '''
# Heading one
## Heading two
### Heading three
#### Heading four
##### Heading five
###### Heading six

Text with `inline code`, <kbd>Ctrl</kbd> and a [link](https://example.com).

> quote

> [!NOTE]
> alert

| Head |
|---|
| cell |

```python
def f(x): return "s" + str(1.5)  # comment
```

```
plain code
```

Term[^1]

[^1]: footnote
''';

double _contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (math.max(x, y) + .05) / (math.min(x, y) + .05);
}

ThemeData _theme(Brightness b) => ThemeData(
  colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo, brightness: b),
);

/// Every piece of text on the page with the colour it is painted in.
List<(String, TextStyle)> _texts(WidgetTester t) {
  final found = <(String, TextStyle)>[];
  void walk(InlineSpan span, TextStyle inherited) {
    if (span is! TextSpan) return;
    final style = inherited.merge(span.style);
    if ((span.text ?? '').trim().isNotEmpty) found.add((span.text!.trim(), style));
    for (final child in span.children ?? const <InlineSpan>[]) {
      walk(child, style);
    }
  }

  for (final p in t.allRenderObjects.whereType<RenderParagraph>()) {
    walk(p.text, const TextStyle());
  }
  return found;
}

void main() {
  for (final compact in [false, true]) {
    testWidgets('Markdown is readable in dark mode, compact headings: $compact', (t) async {
      t.view.physicalSize = const Size(900, 3000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final theme = _theme(Brightness.dark);
      await t.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: SingleChildScrollView(child: CoursiveMarkdown(_document, compactHeadings: compact)),
          ),
        ),
      );
      final texts = _texts(t);
      expect(texts.map((e) => e.$1), containsAll(['Heading one', 'Heading six', 'inline code', 'Head', 'plain code']));
      for (final (text, style) in texts) {
        expect(
          _contrast(style.color!, theme.colorScheme.surfaceContainer),
          greaterThanOrEqualTo(4.5),
          reason: '"$text" is painted in ${style.color}',
        );
      }
      final heading = texts.firstWhere((e) => e.$1 == 'Heading one').$2;
      expect(heading.fontSize, compact ? 18 : 32);
    });
  }

  test('colours inside a formula stay readable on a dark surface', () {
    final dark = _theme(Brightness.dark).colorScheme, light = _theme(Brightness.light).colorScheme;
    for (final color in ['black', 'blue', '#000', '112233']) {
      final source = '\\textcolor{$color}{x} + y';
      expect(mathOnSurface(source, light), source);
      final lifted = RegExp(r'\{#([0-9a-f]{6})\}').firstMatch(mathOnSurface(source, dark))![1]!;
      expect(_contrast(Color(0xff000000 | int.parse(lifted, radix: 16)), dark.surface), greaterThanOrEqualTo(4.5));
    }
    expect(mathOnSurface(r'\color{yellow}{x}', dark), r'\color{yellow}{x}');
    expect(mathOnSurface(r'\colorbox{yellow}{x}', dark), r'\colorbox{yellow}{\color{black}x}');
  });

  testWidgets('a page exported from dark mode keeps dark headings on its light paper', (t) async {
    await t.pumpWidget(
      MaterialApp(
        theme: _theme(Brightness.dark),
        home: const Scaffold(body: Text('body')),
      ),
    );
    final card = StudyCard(
      id: 'md',
      type: 'text',
      layer: 'main',
      format: 'markdown',
      text: '# HEADING',
      rect: const Rect.fromLTWH(0, 0, 280, 140),
    );
    late Future<PaperLayout> task;
    await t.runAsync(() async {
      task = renderPaper(t.element(find.text('body')), card);
    });
    await t.pump();
    final darkest = await t.runAsync(() async {
      final paper = await task.timeout(const Duration(seconds: 15));
      final image = (await (await ui.instantiateImageCodec(paper.tiles.first.bytes)).getNextFrame()).image;
      final pixels = (await image.toByteData())!;
      var least = 255;
      for (var i = 0; i < pixels.lengthInBytes; i += 4) {
        least = math.min(least, pixels.getUint8(i));
      }
      return least;
    });
    expect(darkest, lessThan(80));
  });
}
