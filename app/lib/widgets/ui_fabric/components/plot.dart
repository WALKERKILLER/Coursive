import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../theme/tokens.dart';
import '../math_eval.dart';

List<Color> curvePalette(ColorScheme cs) => [
  cs.primary,
  cs.tertiary,
  cs.error,
  cs.secondary,
];

String _axis(double n) {
  if (n == 0) return '0';
  if (n.abs() >= 10000 || n.abs() < .01) return n.toStringAsExponential(1);
  return n.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
}

String formatScalar(double? n) {
  if (n == null || !n.isFinite) return '—';
  return double.parse(n.toStringAsPrecision(6))
      .toString()
      .replaceFirst(RegExp(r'\.0$'), '');
}

/// Numeric plugin series only. No script, expression or URL is evaluated.
class FabricSeries extends StatelessWidget {
  const FabricSeries(this.values, {super.key});
  final List<double> values;
  @override
  Widget build(BuildContext context) => SizedBox(
    height: 180,
    width: double.infinity,
    child: CustomPaint(
      painter: FabricPlotPainter(
        PlotSamples.series(values),
        Theme.of(context).colorScheme,
        null,
        Theme.of(context).textTheme.labelMedium!,
      ),
    ),
  );
}

class PlotSamples {
  PlotSamples.series(List<double> values) {
    left = 0;
    right = math.max(1, values.length - 1).toDouble();
    if (values.isEmpty || values.any((v) => !v.isFinite)) return;
    final lo = values.reduce(math.min), hi = values.reduce(math.max);
    final pad = lo == hi ? math.max(1.0, lo.abs() * .1) : (hi - lo) * .1;
    final lower = lo - pad, upper = hi + pad;
    if ((upper - lower).isFinite && upper > lower) {
      bottom = lower;
      top = upper;
      curves.add(values.length == 1 ? [values.first, values.first] : values);
    }
  }

  PlotSamples(
    List<MathExpression> functions,
    Map<String, double> values,
    String domain,
    List<String> marks,
  ) {
    final limits = domain
        .split('..')
        .map((s) => double.tryParse(s.trim()))
        .toList();
    if (limits case [final double a, final double b]
        when a < b && (b - a).isFinite) {
      left = a;
      right = b;
    }
    final env = Map<String, double>.of(values);
    final ys = <double>[];
    for (final fn in functions) {
      final points = <double?>[];
      for (var i = 0; i < 240; i++) {
        env['x'] = x(i);
        final y = fn.evaluate(env);
        points.add(y);
        if (y != null) ys.add(y);
      }
      curves.add(points);
    }
    for (final mark in marks) {
      final pair = mark
          .replaceAll(RegExp(r'[()]'), '')
          .trim()
          .split(RegExp(r'[\s,，]+'));
      final x = double.tryParse(pair.first);
      if (x == null || !x.isFinite) continue;
      env['x'] = x;
      final y =
          double.tryParse(pair.elementAtOrNull(1) ?? '') ??
          functions.firstOrNull?.evaluate(env);
      if (y != null && y.isFinite) markers.add(Offset(x, y));
    }
    if (ys.isEmpty) return;
    ys.sort();
    final lo = ys[((ys.length - 1) * .05).floor()],
        hi = ys[((ys.length - 1) * .95).ceil()];
    final spread = hi - lo;
    if (!spread.isFinite) return;
    final pad = spread == 0 ? math.max(1.0, lo.abs() * .1) : spread * .1;
    final lower = (lo - ys.first > spread * 2 ? lo : ys.first) - pad;
    final upper = (ys.last - hi > spread * 2 ? hi : ys.last) + pad;
    if (upper > lower && (upper - lower).isFinite) {
      bottom = lower;
      top = upper;
    }
  }
  double left = -5, right = 5, bottom = -1, top = 1;
  final curves = <List<double?>>[];
  final markers = <Offset>[];
  double x(int i) => left + (right - left) * (i / 239);
}

class FabricPlot extends StatefulWidget {
  const FabricPlot({
    super.key,
    required this.expressions,
    required this.values,
    required this.domain,
    required this.marks,
  });
  final List<MathExpression> expressions;
  final Map<String, double> values;
  final String domain;
  final List<String> marks;
  @override
  State<FabricPlot> createState() => _PlotState();
}

class _PlotState extends State<FabricPlot> {
  final _probe = ValueNotifier<double?>(null);
  @override
  void dispose() {
    _probe.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final samples = PlotSamples(
      widget.expressions,
      widget.values,
      widget.domain,
      widget.marks,
    );
    final cs = Theme.of(context).colorScheme;
    return RepaintBoundary(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: cs.surfaceContainerLowest,
          borderRadius: Corners.all(Corners.md),
        ),
        child: MouseRegion(
          onHover: (e) => _probe.value = e.localPosition.dx,
          onExit: (_) => _probe.value = null,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (e) => _probe.value = e.localPosition.dx,
            onHorizontalDragUpdate: (e) => _probe.value = e.localPosition.dx,
            child: SizedBox(
              height: 210,
              width: double.infinity,
              child: CustomPaint(
                painter: FabricPlotPainter(
                  samples,
                  Theme.of(context).colorScheme,
                  _probe,
                  Theme.of(context).textTheme.labelMedium!,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class FabricPlotPainter extends CustomPainter {
  FabricPlotPainter(this.data, this.colors, this.probe, this.labelStyle)
    : super(repaint: probe);
  final TextStyle labelStyle;
  final PlotSamples data;
  final ColorScheme colors;
  final ValueNotifier<double?>? probe;
  @override
  void paint(Canvas canvas, Size size) {
    if (size.width < 96 || size.height < 60 || data.curves.isEmpty) return;
    const inset = 54.0;
    final width = size.width - inset - Space.lg,
        height = size.height - Space.xxxl;
    canvas.save();
    canvas.translate(inset, Space.lg);
    final yScale = data.top - data.bottom;
    double sx(double x) => (x - data.left) / (data.right - data.left) * width;
    double sy(double y) => (data.top - y) / yScale * height;
    final paint = Paint()
      ..color = colors.outlineVariant.withValues(alpha: .5)
      ..strokeWidth = 1;
    void vertical(double x) =>
        canvas.drawLine(Offset(x, 0), Offset(x, height), paint);
    void horizontal(double y) =>
        canvas.drawLine(Offset(0, y), Offset(width, y), paint);
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    for (var i = 0; i <= 8; i++) {
      vertical(i * width / 8);
      horizontal(i * height / 8);
    }
    paint.color = colors.outline;
    if (data.left <= 0 && data.right >= 0) vertical(sx(0));
    if (data.bottom <= 0 && data.top >= 0) horizontal(sy(0));
    final palette = curvePalette(colors);
    for (final (n, curve) in data.curves.indexed) {
      final path = Path();
      double? last;
      for (final (i, y) in curve.indexed) {
        if (y == null || y < data.bottom - yScale || y > data.top + yScale) {
          last = null;
          continue;
        }
        final px = i * width / (curve.length - 1), py = sy(y);
        if (!py.isFinite) {
          last = null;
          continue;
        }
        if (last == null || (last - py).abs() > height) {
          path.moveTo(px, py);
        } else {
          path.lineTo(px, py);
        }
        last = py;
      }
      canvas.drawPath(
        path,
        paint
          ..color = palette[n % palette.length]
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
    paint.style = PaintingStyle.fill;
    for (final p in data.markers) {
      final point = Offset(sx(p.dx), sy(p.dy));
      if ((Offset.zero & size).contains(point)) {
        canvas.drawCircle(point, Space.xs, paint..color = colors.error);
      }
    }
    canvas.restore();
    void label(String text, Offset origin, {bool axis = false}) {
      final tp = TextPainter(
        text: TextSpan(
          text: text,
          style: labelStyle.copyWith(
            color: axis ? colors.onSurfaceVariant : colors.onSurface,
            backgroundColor: axis ? null : colors.surfaceContainerHigh,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: axis ? inset - Space.sm : width);
      final yLabel = axis && origin.dx < 0;
      final x = yLabel
          ? -tp.width - Space.sm
          : origin.dx.clamp(0.0, math.max(0.0, width - tp.width));
      tp.paint(
        canvas,
        Offset(x.toDouble(), yLabel ? origin.dy - tp.height / 2 : origin.dy),
      );
      tp.dispose();
    }

    label(_axis(data.top), const Offset(-1, 0), axis: true);
    label(_axis(data.bottom), Offset(-1, height), axis: true);
    label(_axis(data.left), Offset(0, height + Space.xs), axis: true);
    if (width > 90) {
      label(_axis(data.right), Offset(width, height + Space.xs), axis: true);
    }
    final cursor = probe?.value;
    if (cursor != null) {
      final i = ((cursor - inset) / width * 239).round().clamp(0, 239);
      paint
        ..color = colors.onSurface
        ..strokeWidth = 1;
      vertical(i * width / 239);
      final values = [for (final curve in data.curves) curve[i]];
      for (final y in values.whereType<double>()) {
        if (y >= data.bottom && y <= data.top) horizontal(sy(y));
      }
      label(
        'x = ${formatScalar(data.x(i))}   y = ${values.map(formatScalar).join(", ")}',
        Offset(cursor - inset + Space.sm, Space.lg),
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(FabricPlotPainter old) =>
      old.data != data ||
      old.colors != colors ||
      old.probe != probe ||
      old.labelStyle != labelStyle;
}
