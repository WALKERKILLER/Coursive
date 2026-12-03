part of 'study_document.dart';

class InkPoint {
  const InkPoint(this.p, this.pressure);
  final Offset p;
  final double pressure;
  static InkPoint lerp(InkPoint a, InkPoint b, double t) => InkPoint(
    Offset.lerp(a.p, b.p, t)!,
    a.pressure + (b.pressure - a.pressure) * t,
  );
  List<double> json() => [p.dx, p.dy, pressure];
}

class StudyStroke {
  StudyStroke({
    required this.id,
    required this.layer,
    required this.points,
    required this.color,
    required this.width,
    this.tool = 'pen',
    this.anchor = '',
    this.page = 0,
    String? gesture,
    this.brush,
  }) : gesture = gesture ?? id;
  final String id, layer, tool, anchor, gesture;
  final int page;
  final List<InkPoint> points;
  final int color;
  final double width;
  final StudyBrush? brush;

  StudyStroke copyWith({
    String? id,
    String? layer,
    String? anchor,
    int? page,
    String? gesture,
    List<InkPoint>? points,
    double? width,
    int? color,
  }) => StudyStroke(
    id: id ?? this.id,
    layer: layer ?? this.layer,
    anchor: anchor ?? this.anchor,
    page: page ?? this.page,
    gesture: gesture ?? this.gesture,
    points: points ?? this.points,
    width: width ?? this.width,
    color: color ?? this.color,
    tool: tool,
    brush: brush,
  );

  late final Rect bounds = points.fold<Rect>(
    Rect.fromCircle(center: points.first.p, radius: width),
    (r, p) => r.expandToInclude(Rect.fromCircle(center: p.p, radius: width)),
  );
  // Pictures are bounded to 64 segments. Long input never regenerates its prefix.
  // CustomPainter's repaint boundary: https://api.flutter.dev/flutter/rendering/CustomPainter-class.html
  Picture? _picture, _darkPicture;

  /// [dark] draws dark ink light for dark paper (see [inkOnDark]).
  void paint(Canvas canvas, {bool dark = false}) {
    Picture record(int c) {
      final recorder = PictureRecorder();
      paintInk(
        Canvas(recorder),
        points,
        c,
        width,
        tool,
        brush: brush,
        darkPaper: dark,
      );
      return recorder.endRecording();
    }

    final picture = dark
        ? (_darkPicture ??= record(inkOnDark(color, tool)))
        : (_picture ??= record(color));
    canvas.drawPicture(picture);
  }

  Map<String, dynamic> json() => {
    'id': id,
    'layer': layer,
    'anchor': anchor,
    'page': page,
    'gesture': gesture,
    if (brush != null) 'brush': brush!.json(),
    'color': color,
    'width': width,
    'tool': tool,
    'points': points.map((p) => p.json()).toList(),
  };
  factory StudyStroke.fromJson(Map m) => StudyStroke(
    id: '${m['id']}',
    layer: '${m['layer']}',
    anchor: '${m['anchor'] ?? ''}',
    page: (m['page'] as num? ?? 0).toInt(),
    gesture: m['gesture'] as String?,
    brush: m['brush'] is Map ? StudyBrush.fromJson(m['brush'] as Map) : null,
    color: (m['color'] as num).toInt(),
    width: _n(m['width'], 3),
    tool: '${m['tool']}',
    points: [
      for (final p in m['points'] as List)
        InkPoint(Offset(_n(p[0]), _n(p[1])), _n(p[2], .5)),
    ],
  );
}

/// The colour ink takes on dark paper: dark ink turns light with its hue
/// kept, so notes written on white paper stay legible in dark mode. Saved
/// colours never change; highlighters and light ink stay as they are.
int inkOnDark(int color, [String tool = 'pen']) {
  if (tool == 'highlighter') return color;
  final hsl = HSLColor.fromColor(Color(color));
  if (hsl.lightness >= .55) return color;
  return hsl
      .withLightness((1 - hsl.lightness).clamp(.74, .92))
      .toColor()
      .toARGB32();
}

/// Whether ink anchored to [type] sits on a printed page (PDF, image) that
/// keeps its light background in dark mode.
bool studyOnPrintedPage(String? type) =>
    type == 'pdf' || type == 'image';

void paintInk(
  Canvas canvas,
  List<InkPoint> points,
  int color,
  double width,
  String tool, {
  bool darkPaper = false,
  StudyBrush? brush,
}) {
  if (points.isEmpty) return;
  final paint = Paint()
    ..color = Color(color)
        .withValues(alpha: brush?.opacity ?? (tool == 'highlighter' ? .3 : 1))
    ..blendMode = tool == 'highlighter' && !darkPaper
        ? BlendMode.darken
        : BlendMode.srcOver
    ..strokeCap = brush?.squareTip == true ? StrokeCap.square : StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  if (points.length == 1) {
    if (tool == 'highlighter' && brush?.squareTip == true) {
      canvas.drawRect(
        Rect.fromCenter(center: points.first.p, width: width, height: width),
        paint,
      );
    } else {
      canvas.drawCircle(points.first.p, width * .5, paint);
    }
    return;
  }
  if (tool == 'highlighter') {
    final path = Path()..moveTo(points.first.p.dx, points.first.p.dy);
    for (final point in points.skip(1)) {
      path.lineTo(point.p.dx, point.p.dy);
    }
    canvas.drawPath(
      path,
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = width,
    );
    return;
  }
  // A constant-width opaque round pen has the same outline along a single
  // round-joined path. Submit it once, including when replaying legacy ink.
  final fixedWidth =
      brush?.family == 'ballpoint' ||
      brush?.pressure == 0 ||
      points.every((p) => p.pressure == points.first.pressure);
  if (fixedWidth &&
      brush?.family != 'pencil' &&
      brush?.squareTip != true &&
      (brush?.opacity ?? 1) == 1 &&
      points.length > 2) {
    paint.strokeWidth =
        width *
        (brush?.radiusScale(points.first.pressure) ??
            (.35 + .65 * points.first.pressure));
    final path = Path()..moveTo(points.first.p.dx, points.first.p.dy);
    var hasLength = false;
    for (final p in points.skip(1)) {
      hasLength |= p.p != points.first.p;
      path.lineTo(p.p.dx, p.p.dy);
    }
    if (hasLength) {
      canvas.drawPath(path, paint..style = PaintingStyle.stroke);
    } else {
      canvas.drawCircle(points.first.p, paint.strokeWidth / 2, paint);
    }
    return;
  }
  for (var i = 1; i < points.length; i++) {
    paint.strokeWidth =
        width *
        (brush != null
            ? brush.radiusScale(
                (points[i].pressure + points[i - 1].pressure) / 2,
              )
            : tool == 'highlighter'
            ? 1
            : .35 + .65 * (points[i].pressure + points[i - 1].pressure) / 2);
    canvas.drawLine(points[i - 1].p, points[i].p, paint);
    if (brush?.family == 'pencil') {
      final delta = points[i].p - points[i - 1].p;
      if (delta.distance > 0) {
        final normal =
            Offset(-delta.dy, delta.dx) /
            delta.distance *
            paint.strokeWidth *
            .22;
        final grain = Paint()
          ..color = Color(color).withValues(alpha: brush!.opacity * .18)
          ..strokeWidth = math.max(.25, width * .08);
        canvas.drawLine(points[i - 1].p + normal, points[i].p + normal, grain);
      }
    }
  }
}
