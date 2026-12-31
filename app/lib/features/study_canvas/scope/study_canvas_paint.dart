import 'dart:math' as math;
import 'dart:ui' show PointMode;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:provider/provider.dart';

import '../camera/canvas_camera_motion.dart';
import '../ink/canvas_ink_gesture.dart';
import '../ink/study_viewport_culling.dart';
import '../model/study_document.dart';
import '../model/study_document_index.dart';
import '../model/study_theme.dart';
import '../model/study_transform.dart';

/// Only the original white default follows the theme.
Color studyPaperTone(int color, ColorScheme cs) =>
    color == 0xffffffff && cs.brightness == Brightness.dark ? cs.surfaceContainerLow : Color(color);

/// Resolve the displayed surfaces once per build, never per sample. Printed
/// pages retain their white backing even in a dark workspace.
typedef InkPaperTone = ({bool canvas, bool card});

InkPaperTone inkPaperTone(BuildContext context, int paperColor) {
  bool dark(Color surface) => ThemeData.estimateBrightnessForColor(surface) == Brightness.dark;
  return (
    canvas: dark(studyPaperTone(paperColor, Theme.of(context).colorScheme)),
    card: dark(StudyChrome.of(context).paper),
  );
}

bool _darkFor(InkPaperTone tone, StudyCard? card) =>
    card == null || card.isSection ? tone.canvas : tone.card && !studyOnPrintedPage(card.type);

class CanvasPaper extends CustomPainter {
  CanvasPaper({this.document, super.repaint, this.style = 'ruled', this.color = 0xffffffff, this.scheme});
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
      ..color = tone.computeLuminance() > .5 ? const Color(0x1826354a) : const Color(0x1fffffff)
      ..strokeWidth = .7;
    final left = camera.dx % spacing, top = camera.dy % spacing;
    final rows = ((s.height - top) / spacing).ceil();
    final columns = ((s.width - left) / spacing).ceil();
    final dots = style != 'ruled' && style != 'grid';
    // Submit one display-list operation for the whole pattern. Spacing has a
    // screen-space lower bound so a wide view cannot multiply the work.
    final points = Float32List(dots ? 2 * rows * columns : 4 * (rows + (style == 'grid' ? columns : 0)));
    var i = 0;
    for (var row = 0; row < rows; row++) {
      final y = top + spacing * row;
      if (dots) {
        for (var col = 0; col < columns; col++) {
          points[i++] = left + spacing * col;
          points[i++] = y;
        }
      } else {
        points[i++] = 0;
        points[i++] = y;
        points[i++] = s.width;
        points[i++] = y;
      }
    }
    if (style == 'grid') {
      for (var col = 0; col < columns; col++) {
        final x = left + spacing * col;
        points[i++] = x;
        points[i++] = 0;
        points[i++] = x;
        points[i++] = s.height;
      }
    }
    if (dots) {
      line.strokeCap = StrokeCap.round;
      line.strokeWidth = 1.6;
    }
    c.drawRawPoints(dots ? PointMode.points : PointMode.lines, points, line);
  }

  @override
  bool shouldRepaint(CanvasPaper old) =>
      old.document != document || old.style != style || old.color != color || old.scheme != scheme;
}

/// A paused drawing is sampled once. Keep this separate from live ink so a
/// stylus move does not submit thousands of old brush paths to the GPU.
class CanvasStoredInkLayer extends StatefulWidget {
  const CanvasStoredInkLayer({super.key, required this.painter, required this.pixelRatio});
  final CanvasInkScene painter;
  final double pixelRatio;
  @override
  State<CanvasStoredInkLayer> createState() => _StoredInkLayerState();
}

class _StoredInkLayerState extends State<CanvasStoredInkLayer> {
  // SnapshotWidget itself disposes its raster on any pixel-ratio change.
  // Keep the allocated ratio until the covered strokes or their bounds change.
  late double _sampleRatio = widget.pixelRatio;
  final controller = SnapshotController(allowSnapshotting: true);
  @override
  void didUpdateWidget(CanvasStoredInkLayer old) {
    super.didUpdateWidget(old);
    if (widget.painter.shouldRepaint(old.painter)) {
      _sampleRatio = widget.pixelRatio;
      controller.clear();
    }
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ink = RepaintBoundary(child: CustomPaint(isComplex: true, painter: widget.painter));
    return MediaQuery(
      data: MediaQuery.of(context).copyWith(devicePixelRatio: _sampleRatio),
      child: SnapshotWidget(controller: controller, child: ink),
    );
  }
}

class CanvasInkScene extends CustomPainter {
  CanvasInkScene(this.ink, this.stage, this.pictures, {this.paper});
  static void Function(String cardId)? onPaperPaint;
  final String? paper;
  final CanvasInkPictures pictures;
  final List<(StudyStroke, bool)> ink;
  final Rect stage;

  // Capture both stroke identity and paper color: card visibility and the
  // document can change in place between paints, including after undo.
  static List<(StudyStroke, bool)> visible(
    StudyDocument d,
    Iterable<StudyStroke> strokes,
    bool inlinePDF,
    InkPaperTone tone,
  ) {
    final visible = <(StudyStroke, bool)>[];
    for (final stroke in strokes) {
      if (!d.strokeVisible(stroke) || d.strokeById(stroke.id)?.space == InkSpace.markdown) continue;
      final card = d.cardById(stroke.anchor);
      if (inlinePDF &&
          card != null &&
          ((card.nativePdf && !card.collapsed) ||
              (card.type == 'pdf' && card.pdfColumn.isNotEmpty && (d.cardById(card.pdfColumn)?.nativePdf ?? false)))) {
        continue;
      }
      visible.add((stroke, _darkFor(tone, card)));
    }
    return visible;
  }

  // Split only on selection boundaries so translucent strokes retain their
  // original compositing order. Each run is recorded once per gesture.
  static Widget dragging(
    List<(StudyStroke, bool)> ink,
    Rect stage,
    StudyTransformSession session,
    CanvasInkPictures pictures,
  ) {
    final runs = <Widget>[];
    bool moves(int i) => session.strokeIds.contains(ink[i].$1.id);
    for (int start = 0; start < ink.length;) {
      final moving = moves(start);
      var end = start + 1;
      while (end < ink.length && moves(end) == moving) {
        end++;
      }
      final layer = RepaintBoundary(
        child: CustomPaint(painter: CanvasInkScene(ink.sublist(start, end), stage, pictures)),
      );
      runs.add(moving ? TransientTransformLayer(session: session, origin: stage.topLeft, child: layer) : layer);
      start = end;
    }
    return Stack(fit: StackFit.expand, children: runs);
  }

  @override
  void paint(Canvas c, Size s) {
    c.save();
    if (paper case final id?) onPaperPaint?.call(id);
    c.translate(-stage.left, -stage.top);
    pictures.paint(c, ink);
    c.restore();
  }

  @override
  bool shouldRepaint(CanvasInkScene old) => old.stage != stage || old.paper != paper || !listEquals(ink, old.ink);
  @override
  bool shouldRebuildSemantics(CanvasInkScene oldDelegate) => false;
}

class CanvasInkTail extends CustomPainter {
  CanvasInkTail({
    required this.document,
    required this.gesture,
    required this.prediction,
    required this.shape,
    required this.tone,
    required Listenable repaint,
  }) : super(repaint: repaint);
  final StudyDocument document;
  final CanvasInkGesture gesture;
  final List<InkPoint> Function() prediction;
  final List<InkPoint>? Function() shape;
  final InkPaperTone tone;

  @override
  void paint(Canvas c, Size s) {
    final fitted = shape();
    // An extrapolated marker would copy the entire translucent path on
    // every sample. Keep the continuous measured stroke on long drags.
    final forecast = gesture.tool == 'highlighter' && gesture.points.length > 128 ? const <InkPoint>[] : prediction();
    final p = fitted ?? gesture.tail(forecast);
    if (p.isEmpty) return;
    final darkPaper = _darkFor(tone, document.cardById(gesture.anchor));
    c.save();
    c.translate(document.camera.dx, document.camera.dy);
    c.scale(document.zoom);
    paintInk(
      c,
      p,
      gesture.color,
      gesture.width,
      gesture.tool,
      brush: fitted == null ? gesture.tailBrush : gesture.brush,
      darkPaper: darkPaper,
      live: true,
      markerPath: fitted == null ? gesture.markerPath(forecast) : null,
    );
    c.restore();
  }

  @override
  bool shouldRepaint(CanvasInkTail old) => old.document != document || old.tone != tone;
  @override
  bool shouldRebuildSemantics(CanvasInkTail oldDelegate) => false;
}

/// Applies the current world or selection matrix at paint and hit-test time.
/// Changing the view leaves the child mounted, including embedded readers.
class TransientTransformLayer extends SingleChildRenderObjectWidget {
  TransientTransformLayer({
    super.key,
    required StudyTransformSession? session,
    required Offset origin,
    required super.child,
    bool card = false,
  }) : _source = session,
       _matrix = session == null ? null : (() => session.localMatrix(origin, card: card));

  TransientTransformLayer.camera({
    super.key,
    required Listenable camera,
    required StudyDocument document,
    required Offset origin,
    required super.child,
  }) : _source = camera,
       _matrix = (() => ViewportTransform.of(document).matrix(origin));

  final Listenable? _source;
  final Matrix4 Function()? _matrix;

  @override
  RenderTransform createRenderObject(BuildContext context) => _PreviewTransform(_source, _matrix);

  @override
  void updateRenderObject(BuildContext context, covariant RenderTransform renderObject) {
    (renderObject as _PreviewTransform).bind(_source, _matrix);
  }
}

class _PreviewTransform extends RenderTransform {
  _PreviewTransform(this.source, this.matrix) : super(transform: Matrix4.identity());

  Listenable? source;
  Matrix4 Function()? matrix;

  void bind(Listenable? next, Matrix4 Function()? compute) {
    if (source != next) {
      if (attached) source?.removeListener(_sync);
      source = next;
      if (attached) source?.addListener(_sync);
    }
    if (matrix == compute) return;
    matrix = compute;
    _sync();
  }

  void _sync() {
    // A stationary card needs no inverse matrix for stylus and mouse hits.
    transformHitTests = matrix != null;
    transform = matrix?.call() ?? Matrix4.identity();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    source?.addListener(_sync);
    _sync();
  }

  @override
  void detach() {
    source?.removeListener(_sync);
    super.detach();
  }
}

typedef InkRows = List<(StudyStroke, bool)>;

typedef InkTile = ({Rect area, int start, int end});

/// Keep consecutive opaque strokes together, in paint order. A long line
/// of writing can exceed the GPU edge limit even though its pixels fit.
/// Never split a stroke, flatten a marker or sample a camera-dependent crop.
List<InkTile> inkRasterTiles(InkRows rows, CanvasRasterBudget budget, {required bool preview, double zoom = 1}) {
  const stride = CanvasInkPictures.batchSize;
  if (!budget.enabled || rows.length < stride) return const [];
  final tiles = <InkTile>[];
  var remaining = budget.inkLimit(preview: preview);
  Rect? extent;
  var start = 0;
  var allowLineEnd = false;
  while (start < rows.length && tiles.length < 32) {
    Rect? area;
    var end = start;
    var cost = 0;
    var hitEdge = false;
    for (; end < rows.length; end++) {
      final mark = rows[end].$1;
      if (mark.marker || mark.brush?.family == 'pencil' || (mark.brush?.opacity ?? 1) != 1) break;
      final bounds = mark.bounds.inflate(1);
      // A gap wider than the existing writing wastes most of a texture on
      // transparent pixels. Keep those strokes as pictures. Compare against
      // the whole prefix so a new line after a tile split is still adjacent.
      if (extent != null && end >= 4 && !extent.inflate(extent.longestSide).overlaps(bounds)) {
        break;
      }
      final next = area?.expandToInclude(bounds) ?? bounds;
      final pixels = budget.inkPixels(next.size, 1);
      if (pixels == null) {
        hitEdge = true;
        break;
      }
      if (pixels > remaining) break;
      extent = start == 0 ? next : extent!.expandToInclude(bounds);
      area = next;
      cost = pixels;
    }
    final short = end - start < 4;
    if (area == null || (short && !allowLineEnd)) break;
    tiles.add((area: area, start: start, end: end));
    // A single complete batch can be oversampled. Otherwise let one short
    // run finish a line at the texture edge only at native scale or below.
    allowLineEnd = hitEdge && !short && tiles.first.end < stride && zoom <= 1;
    remaining -= cost;
    start = end;
  }
  if (start < stride) return const [];
  final first = tiles.first;
  final box = first.area;
  if (zoom < 1 || first.end < stride || tiles.length == 1) return tiles;

  // Long lines can fill most of the budget with transparent gutters.
  // Cut only between complete runs, preserving the original pixel grid,
  // oversampling policy and vector suffix. Leave minified textures intact
  // because each image's dimensions influence mipmap sampling.
  final bands = <InkTile>[];
  final ratio = budget.pixelRatio;
  var top = box.top, bottom = top;
  var from = 0;
  InkTile band(int end) => (area: Rect.fromLTRB(box.left, top, box.right, bottom), start: from, end: end);
  for (var i = 0; i < first.end; i++) {
    final bounds = rows[i].$1.bounds.inflate(1);
    if (bounds.top < top) return tiles;
    if (i - from >= 4 && bounds.top - bottom > math.max(bottom - top, bounds.height)) {
      final y = box.top + ((bounds.top - box.top) * ratio).floor() / ratio;
      if ((y - bottom) * ratio >= 1) {
        if (bands.length + tiles.length >= 32) return tiles;
        bands.add(band(i));
        from = i;
        top = y;
      }
    }
    bottom = math.max(bottom, bounds.bottom);
  }
  if (bands.isEmpty || first.end - from < 4) return tiles;
  return [...bands, band(first.end), ...tiles.skip(1)];
}

/// Keep the last structural projection intact while writing. A lift touches
/// only the new samples and a tail of fewer than one picture's worth of rows.
/// Once full, that tail becomes a retained vector layer in the same z-order.
class RetainedInk extends StatefulWidget {
  const RetainedInk({
    super.key,
    this.history,
    required this.changes,
    required this.project,
    required this.pictures,
    required this.stage,
    this.paper,
    this.body,
    this.paperHistory,
  }) : assert((history == null) != (paperHistory == null));

  final Widget? history;
  final InkBatch changes;
  final InkRows Function(List<StudyStroke>) project;
  final CanvasInkPictures pictures;
  final Rect stage;
  final String? paper;
  final Widget? body;
  final InkRows Function()? paperHistory;

  @override
  State<RetainedInk> createState() => _RetainedInkState();
}

class _RetainedInkState extends State<RetainedInk> {
  final _sealed = <Widget>[];
  final _tail = ValueNotifier<InkRows>(const []);
  late Widget _history;
  double _bottom = 0;

  @override
  void initState() {
    super.initState();
    widget.changes.addListener(_onInk);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Undo and redo notify the document. Appended strokes use the paper's incremental stream.
    if (widget.paper != null) context.watch<StudyDocument?>();
    _reset();
  }

  @override
  void didUpdateWidget(RetainedInk oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.changes != widget.changes) {
      oldWidget.changes.removeListener(_onInk);
      widget.changes.addListener(_onInk);
    }
    _reset();
  }

  void _reset() {
    // A fresh projection (stage move, erase, undo, theme or visibility
    // change) already contains the previously appended rows.
    _sealed.clear();
    _tail.value = const [];
    if (widget.paperHistory case final project?) {
      final rows = project();
      _bottom = rows.fold(0.0, (value, row) => math.max(value, row.$1.bounds.bottom + 18));
      _history = RepaintBoundary(
        child: CustomPaint(painter: CanvasInkScene(rows, widget.stage, widget.pictures, paper: widget.paper)),
      );
    } else {
      _history = widget.history!;
    }
  }

  @override
  void dispose() {
    widget.changes.removeListener(_onInk);
    _tail.dispose();
    super.dispose();
  }

  Widget _layer(InkRows rows) => RepaintBoundary(
    child: CustomPaint(
      willChange: true,
      painter: CanvasInkScene(rows, widget.stage, widget.pictures, paper: widget.paper),
    ),
  );

  void _onInk() {
    if (widget.changes.added.isEmpty) {
      setState(_reset);
      return;
    }
    final rows = widget.project(widget.changes.added);
    if (rows.isEmpty) return;
    final oldHeight = _bottom;
    if (widget.paper != null) {
      for (final (s, _) in rows) {
        _bottom = math.max(_bottom, s.bounds.bottom + 18);
      }
    }
    const stride = CanvasInkPictures.batchSize;
    final next = [..._tail.value, ...rows];
    var start = 0;
    while (start + stride <= next.length) {
      _sealed.add(_layer(next.sublist(start, start + stride)));
      start += stride;
    }
    _tail.value = start == 0 ? next : next.sublist(start);
    if (start > 0 || oldHeight != _bottom) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final layers = Stack(
      fit: StackFit.expand,
      children: [
        _history,
        ..._sealed,
        ValueListenableBuilder<InkRows>(
          valueListenable: _tail,
          builder: (_, rows, _) => rows.isEmpty ? const SizedBox.shrink() : _layer(rows),
        ),
      ],
    );
    if (widget.body == null) return layers;
    return Stack(
      children: [
        RepaintBoundary(child: widget.body),
        SizedBox(height: _bottom),
        Positioned.fill(
          child: IgnorePointer(
            child: RepaintBoundary(key: ValueKey('study-paper-ink/${widget.paper}'), child: layers),
          ),
        ),
      ],
    );
  }
}
