import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'canvas_pointer_contacts.dart';
import 'canvas_ports.dart';
import 'study_document.dart';
import '../../widgets/ui_fabric/fabric_context.dart';

/// One idle queue per canvas. The camera only changes how existing layers
/// are painted. It never allocates, evicts or requests a readback.
class CardRasterPool {
  CardRasterPool(this.scope);

  final CanvasScope scope;
  static const maxBytes = 96 * 1024 * 1024;
  static const _quiet = Duration(milliseconds: 240);
  late final settled = SettledCanvasScale(scope.document?.zoom ?? 1);
  double pixelRatio = 1;
  final _faces = <_RenderCardRaster>{};
  Timer? _timer;
  bool _queued = false, _pending = false, _disposed = false;
  int _bytes = 0;
  int get bytes => _bytes;

  @visibleForTesting
  Future<ui.Image> Function(RenderRepaintBoundary, double)? debugCapture;

  @visibleForTesting
  int get paintedImages => _faces.where((face) => face._showing).length;

  bool get moving => _timer != null || scope.input.pinching.value;
  bool get _busy =>
      _timer != null ||
      scope.input.pinching.value ||
      scope.input.contacts.active ||
      scope.input.drawingPointer != null ||
      scope.viewport.motion.animating ||
      scope.transfer.snapshotting;

  void cameraChanged() {
    if (_disposed) return;
    // Pinch ownership may already have changed before the first camera
    // frame. Use the timer to detect the first published transform.
    if (_timer == null) {
      for (final face in _faces) {
        if (face._image != null && !face._showing && face._eligible) {
          face.markNeedsPaint();
        }
      }
    }
    _timer?.cancel();
    _timer = Timer(_quiet, _sharpen);
  }

  void _sharpen() {
    _timer = null;
    if (_disposed || !scope.mounted || scope.document == null) return;
    if (_busy) {
      _timer = Timer(_quiet, _sharpen);
      return;
    }
    settled.value = scope.document!.zoom;
    for (final face in _faces) {
      if (face._showing && !face._useImage) face.markNeedsPaint();
    }
    _schedule();
  }

  void _schedule() {
    if (_queued || _pending || _disposed || _faces.isEmpty || _timer != null) {
      return;
    }
    _queued = true;
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      _queued = false;
      if (_disposed ||
          _faces.isEmpty ||
          !scope.mounted ||
          scope.document == null) {
        return;
      }
      if (!_busy) _bakeNext();
    });
    binding.ensureVisualUpdate();
  }

  // A pen or scroll can end without the camera ever moving.
  void pointerEnded() {
    if (_timer != null) cameraChanged();
    _schedule();
  }

  void onScroll(StudyCard card, ScrollNotification event) {
    for (final face in _faces) {
      if (identical(face.card, card)) {
        if (event is ScrollStartNotification) face._scrolling = true;
        if (event is ScrollUpdateNotification) face.invalidate();
        if (event is ScrollEndNotification) {
          face._scrolling = false;
          _schedule();
        }
        return;
      }
    }
  }

  Future<void> _bakeNext() async {
    final view = scope.viewport.visibleWorld;
    final dpr = pixelRatio;
    final zoom = scope.document!.zoom;
    final candidates = _faces.where((f) => f._ready).toList()
      ..sort((a, b) => a._priority(view).compareTo(b._priority(view)));
    // Fill holes before upgrading resolution. Reserve enough space for
    // both the fallback and the in-flight image, even on a full board.
    _RenderCardRaster? next;
    var scale = 1.0;
    for (final f in candidates) {
      final size = f.size;
      final onScreen = view.overlaps(f.card.visualBounds);
      final edge = onScreen
          ? (size.longestSide * dpr * zoom).clamp(1024.0, 1536.0)
          : 1024.0;
      final ratio = edge / size.longestSide;
      if (f._image == null) {
        next = f;
        scale = ratio;
        break;
      }
      if (next == null &&
          onScreen &&
          !f._showing &&
          (f._scale / ratio - 1).abs() > .28) {
        next = f;
        scale = ratio;
      }
    }
    if (next == null) return;
    final size = next.size;
    final cost = (size.width * scale).ceil() * (size.height * scale).ceil() * 4;
    if (_bytes + cost > maxBytes) {
      final victims = <_RenderCardRaster>[];
      var free = maxBytes - _bytes;
      for (final f in candidates.reversed) {
        if (f == next) break;
        if (f._image == null) continue;
        // A sharper image must never displace another visible reader.
        if (next._image != null && view.overlaps(f.card.visualBounds)) break;
        victims.add(f);
        free += f._cost;
        if (free >= cost) break;
      }
      if (free < cost) return;
      for (final victim in victims) {
        victim._discard();
      }
    }
    final generation = next._generation;
    _pending = true;
    try {
      final boundary = next._boundary;
      final image = await (debugCapture?.call(boundary, scale) ??
          boundary.toImage(pixelRatio: scale));
      if (_disposed ||
          !next.attached ||
          generation != next._generation ||
          !next._ready ||
          _busy ||
          next.size != size) {
        image.dispose();
        return;
      }
      // No await between validation and replacement. A cancelled or
      // superseded capture leaves the previous image and its charge intact.
      final old = next._image;
      _bytes += image.width * image.height * 4 - next._cost;
      next._image = image;
      next._scale = scale;
      old?.dispose();
      if (next._useImage) next.markNeedsPaint();
    } catch (error) {
      // A platform view or a lost graphics context must leave a usable reader.
      if (generation == next._generation) next._failed = true;
    } finally {
      _pending = false;
      _schedule();
    }
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    for (final face in _faces) {
      face._discard();
    }
    settled.dispose();
  }
}

/// The real child remains laid out, hit-testable and accessible even when
/// the compositor uses its last idle image.
class CardRasterBoundary extends SingleChildRenderObjectWidget {
  CardRasterBoundary({
    super.key,
    required this.pool,
    required this.card,
    required Widget child,
  }) : super(
         child: RepaintBoundary(child: _CardContent(child: child)),
       );

  final CardRasterPool pool;
  final StudyCard card;

  @override
  RenderProxyBox createRenderObject(BuildContext context) =>
      _RenderCardRaster(pool, card);

  @override
  void updateRenderObject(BuildContext context, RenderProxyBox renderObject) {
    (renderObject as _RenderCardRaster).bind(pool, card);
  }
}

class _CardContent extends SingleChildRenderObjectWidget {
  const _CardContent({required super.child});
  @override
  RenderProxyBox createRenderObject(BuildContext context) => _Content();
}

class _Content extends RenderProxyBox {
  @override
  void markNeedsPaint() {
    if (attached) (parent?.parent as _RenderCardRaster?)?.invalidate();
    super.markNeedsPaint();
  }
}

class _RenderCardRaster extends RenderProxyBox {
  _RenderCardRaster(this.pool, this.card) : _content = _stamp(card);

  // Some nested readers have their own repaint boundary. Keep the previous
  // values as the document mutates existing card objects in place.
  static Record _stamp(StudyCard c) => (
    c.text,
    c.title,
    c.headerTitle,
    c.page,
    c.path,
    c.source,
    c.collapsed,
    c.rect.size,
    c.contentScale,
    c.quarterTurns,
    c.pdfPaged,
    c.pdfColumn,
  );
  Record _content;
  bool _scrolling = false;
  CardRasterPool pool;
  StudyCard card;
  ui.Image? _image;
  int _generation = 0;
  double _scale = 0;
  bool _showing = false, _failed = false, _painted = false;
  Listenable? _ink;
  static final _filter = Paint()..filterQuality = FilterQuality.low;
  RenderRepaintBoundary get _boundary => child! as RenderRepaintBoundary;

  bool get _eligible {
    final owner = pool.scope;
    return !owner.transfer.snapshotting &&
        owner.viewport.visibility.capture == null &&
        !card.isSection &&
        owner.edits.textCard != card &&
        owner.edits.editingPassage != card.id &&
        owner.media.activeLocalVideo != card.id &&
        (owner.input.drawingPointer == null ||
            owner.input.inkGesture.anchor != card.id) &&
        !owner.scene.runningAside(card);
  }

  bool get _ready =>
      attached &&
      hasSize &&
      !size.isEmpty &&
      !_failed &&
      !_scrolling &&
      _eligible &&
      _painted;
  bool get _useImage =>
      _image != null &&
      _eligible &&
      (pool.moving ||
          !pool.scope.viewport.visibleWorld.overlaps(card.visualBounds) ||
          (pool.scope.document!.zoom * card.contentScale < .48 &&
              !pool.scope.viewport.writing));

  double _priority(Rect view) {
    final bounds = card.visualBounds;
    return (bounds.center - view.center).distanceSquared +
        (bounds.overlaps(view) ? 0 : 1e16);
  }

  void bind(CardRasterPool next, StudyCard value) {
    final content = _stamp(value);
    if (pool == next && card == value) {
      if (_content != content) {
        _content = content;
        invalidate();
      }
      return;
    }
    _content = content;
    if (attached) _remove();
    pool = next;
    card = value;
    if (attached) _register();
    markNeedsPaint();
  }

  void _register() {
    pool._faces.add(this);
    _ink = pool.scope.document?.inkChanges.paper(card.id);
    _ink?.addListener(invalidate);
    pool._schedule();
  }

  void _remove() {
    _ink?.removeListener(invalidate);
    _ink = null;
    pool._faces.remove(this);
    _scrolling = false;
    _discard();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _register();
  }

  @override
  void detach() {
    _remove();
    super.detach();
  }

  int get _cost => _image == null ? 0 : _image!.width * _image!.height * 4;

  void _discard() {
    _generation++;
    final image = _image;
    if (image == null) return;
    pool._bytes -= _cost;
    _image = null;
    image.dispose();
    if (_showing && attached) markNeedsPaint();
  }

  void invalidate() {
    _failed = false;
    _discard();
    pool._schedule();
  }

  @override
  void performLayout() {
    final previous = hasSize ? size : null;
    super.performLayout();
    if (size != previous) invalidate();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    _showing = _useImage;
    if (_showing) {
      // A retained reader can be many screens away. Avoid submitting
      // invisible textures to the GPU as the camera zooms into a chapter.
      if (pool.scope.edits.transformSession == null &&
          !pool.scope.viewport.visibleWorld.overlaps(card.visualBounds)) {
        return;
      }
      final image = _image!;
      context.canvas.drawImageRect(
        image,
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        offset & size,
        _filter,
      );
    } else {
      super.paint(context, offset);
      _painted = true;
    }
  }
}

/// A single hit-test policy for new contacts. Existing contacts are owned
/// by the canvas gesture arbiter, including a drag promoted to a pinch.
class CameraInputGate extends SingleChildRenderObjectWidget {
  const CameraInputGate({
    required this.contacts,
    required super.child,
    super.key,
  });
  final CanvasGestureArbiter contacts;
  @override
  RenderProxyBox createRenderObject(BuildContext context) => _Gate(contacts);
  @override
  void updateRenderObject(BuildContext context, RenderProxyBox renderObject) {
    (renderObject as _Gate).contacts = contacts;
  }
}

class _Gate extends RenderProxyBox {
  _Gate(this.contacts);
  CanvasGestureArbiter contacts;
  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      !contacts.pinching.value && super.hitTest(result, position: position);
}
