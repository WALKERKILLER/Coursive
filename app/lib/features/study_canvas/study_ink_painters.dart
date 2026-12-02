part of 'study_canvas.dart';

/// The paper colour as shown: in dark mode each paper keeps a trace of its
/// hue over the scheme's low container surface.
Color studyPaperTone(int color, ColorScheme cs) =>
    cs.brightness == Brightness.dark
    ? Color.alphaBlend(
        Color(color).withValues(alpha: color == 0xffffffff ? 0 : .06),
        cs.surfaceContainerLow,
      )
    : Color(color);

class _Paper extends CustomPainter {
  _Paper({
    this.document,
    Listenable? repaint,
    this.style = 'ruled',
    this.color = 0xffffffff,
    this.scheme,
  }) : super(repaint: repaint);
  final String style;
  final int color;
  final StudyDocument? document;

  /// Tones the paper for dark mode; null paints [color] as stored.
  final ColorScheme? scheme;
  @override
  void paint(Canvas c, Size s) {
    final tone = scheme == null ? Color(color) : studyPaperTone(color, scheme!);
    c.drawRect(Offset.zero & s, Paint()..color = tone);
    if (style == 'blank') return;
    var spacing = document == null ? 14.0 : 36 * document!.zoom;
    while (document != null && spacing < 22) {
      spacing *= 2;
    }
    final camera = document?.camera ?? Offset.zero;
    final line = Paint()
      ..color = tone.computeLuminance() > .5
          ? const Color(0x1826354a)
          : const Color(0x1fffffff)
      ..strokeWidth = .7;
    for (var y = camera.dy % spacing; y < s.height; y += spacing) {
      if (style == 'ruled' || style == 'grid') {
        c.drawLine(Offset(0, y), Offset(s.width, y), line);
      } else {
        for (var x = camera.dx % spacing; x < s.width; x += spacing) {
          c.drawCircle(Offset(x, y), .8, line);
        }
      }
    }
    if (style == 'grid') {
      for (var x = camera.dx % spacing; x < s.width; x += spacing) {
        c.drawLine(Offset(x, 0), Offset(x, s.height), line);
      }
    }
  }

  @override
  bool shouldRepaint(_Paper old) => true;
}

class _InkScene extends CustomPainter {
  _InkScene(this.ink, this.stage);
  final List<(StudyStroke, bool)> ink;
  final Rect stage;

  // Capture both stroke identity and paper color: card visibility and the
  // document can change in place between paints, including after undo.
  static List<(StudyStroke, bool)> visible(
    StudyDocument d,
    Iterable<StudyStroke> strokes,
    Rect viewport,
    bool inlinePDF,
    bool dark,
  ) {
    if (strokes is List<StudyStroke> && strokes.isEmpty) return const [];
    final cards = {for (final card in d.cards) card.id: card};
    final layers = {
      for (final l in d.layers)
        if (l.visible) l.id,
    };
    final printed = dark
        ? {
            for (final card in d.cards)
              if (studyOnPrintedPage(card.type)) card.id,
          }
        : const <String>{};
    final inCard = inlinePDF
        ? {
            for (final card in d.cards)
              if ((card.type == 'pdfdoc' && !card.collapsed) ||
                  (card.type == 'pdf' &&
                      card.pdfColumn.isNotEmpty &&
                      cards[card.pdfColumn]?.type == 'pdfdoc'))
                card.id,
          }
        : const <String>{};
    final visible = <(StudyStroke, bool)>[];
    for (final stroke in strokes) {
      if (!stroke.bounds.overlaps(viewport) ||
          !layers.contains(stroke.layer) ||
          inCard.contains(stroke.anchor))
        continue;
      final card = cards[stroke.anchor];
      if (card != null &&
          (card.collapsed || (stroke.page != 0 && stroke.page != card.page)))
        continue;
      visible.add((stroke, dark && !printed.contains(stroke.anchor)));
    }
    return visible;
  }

  @override
  void paint(Canvas c, Size s) {
    c.save();
    c.translate(-stage.left, -stage.top);
    for (final (stroke, dark) in ink) {
      stroke.paint(c, dark: dark);
    }
    c.restore();
  }

  @override
  bool shouldRepaint(_InkScene old) =>
      old.stage != stage || !listEquals(ink, old.ink);
  @override
  bool shouldRebuildSemantics(_InkScene old) => false;
}

class _InkTail extends CustomPainter {
  _InkTail({
    required this.document,
    required this.points,
    required this.start,
    required this.color,
    required this.width,
    required this.tool,
    required this.brush,
    required this.darkPaper,
    required Listenable repaint,
  }) : super(repaint: repaint);
  final StudyDocument document;
  final List<InkPoint> Function() points;
  final int Function() start, color;
  final double Function() width;
  final StudyTool Function() tool;
  final StudyBrush Function() brush;
  final bool Function() darkPaper;
  @override
  void paint(Canvas c, Size s) {
    final p = points();
    if (p.isEmpty) return;
    c.save();
    c.translate(document.camera.dx, document.camera.dy);
    c.scale(document.zoom);
    paintInk(
      c,
      p.sublist(start()),
      color(),
      width(),
      tool() == StudyTool.highlighter ? 'highlighter' : 'pen',
      brush: brush(),
      darkPaper: darkPaper(),
    );
    c.restore();
  }

  @override
  bool shouldRepaint(_InkTail old) => true;
  @override
  bool shouldRebuildSemantics(_InkTail old) => false;
}
