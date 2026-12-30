import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import '../../../widgets/ui_fabric/fabric_context.dart';
import '../model/study_document.dart';
import 'canvas_pointer_contacts.dart';
import 'canvas_ports.dart';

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

  final _slots = <StudyCard, _LessonCard>{};
  final _disk = CardRasterCache();
  StudyDocument? _lesson;
  String _appearance = '';
  int _lookupFrames = 0;
  bool _warming = false, _saving = false;
  bool get _idle => !_disposed && scope.mounted && !_busy;

  static bool canCapture(StudyCard c) =>
      !c.isSection &&
      c.type != 'lecture' &&
      c.type != 'video' &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS);

  void prepare(
    StudyDocument d,
    List<StudyCard> cards,
    Rect view,
    Set<String> requiredCards,
    String appearance, {
    required bool progressive,
  }) {
    final reset = _lesson != d || _appearance != appearance;
    final mounted = reset && _lesson == d
        ? {
            for (final s in _slots.values)
              if (s.mounted) s.card,
          }
        : const <StudyCard>{};
    if (reset) {
      _lesson = d;
      _appearance = appearance;
      for (final face in _faces) {
        face.invalidate();
      }
    }
    final current = progressive ? cards.toSet() : const <StudyCard>{};
    _slots.removeWhere((card, slot) {
      if (!reset && current.contains(card)) return false;
      slot.dispose();
      return true;
    });
    if (!progressive) return;
    final fresh = <_LessonCard>[];
    final margin = view.inflate(48 / d.zoom);
    for (final card in cards) {
      final immediate =
          card.isSection ||
          requiredCards.contains(card.id) ||
          scope.transfer.snapshotting ||
          scope.viewport.visibility.capture != null;
      var slot = _slots[card];
      if (slot == null) {
        slot = _LessonCard(this, card, immediate || mounted.contains(card) || margin.overlaps(card.visualBounds));
        _slots[card] = slot;
        if (canCapture(card)) fresh.add(slot);
      } else {
        if (slot.content != _RenderCardRaster._stamp(card)) slot.invalidate();
        if (immediate) slot.mounted = true;
      }
    }
    if (fresh.isNotEmpty) {
      fresh.sort((a, b) => a.priority(view).compareTo(b.priority(view)));
      // Give a hot open a head start without making readers wait for I/O.
      _lookupFrames = 3;
      unawaited(_restore(d, fresh, view));
    }
    _warmNext();
  }

  Widget reader(StudyCard card, Widget Function() build, Color paper, Color ink) {
    final slot = _slots[card];
    if (slot == null) return build();
    return ValueListenableBuilder<bool>(
      valueListenable: slot.ready,
      builder: (_, ready, _) {
        if (slot.mounted || ready) {
          slot.mounted = true;
          return build();
        }
        return IgnorePointer(
          child: RepaintBoundary(child: CustomPaint(painter: _LessonPreview(slot, paper, ink))),
        );
      },
    );
  }

  void _warmNext() {
    if (_warming || !_idle || !_slots.values.any((s) => !s.mounted)) return;
    _warming = true;
    WidgetsBinding.instance.scheduleFrameCallback((_) {
      _warming = false;
      if (!_idle) return;
      if (_lookupFrames > 0 && _slots.values.any((s) => s.loading)) {
        _lookupFrames--;
        _warmNext();
        return;
      }
      final view = scope.viewport.visibleWorld;
      _LessonCard? next;
      for (final slot in _slots.values) {
        if (slot.mounted) continue;
        if (next == null || slot.priority(view) < next.priority(view)) {
          next = slot;
        }
      }
      if (next == null) return;
      next.ready.value = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _warmNext());
    });
  }

  int _edge(StudyCard card, Rect view) => view.overlaps(card.visualBounds)
      ? (card.rect.size.longestSide * pixelRatio * scope.document!.zoom).ceil().clamp(1024, 1536)
      : 1024;

  Future<void> _restore(StudyDocument d, List<_LessonCard> slots, Rect view) async {
    final edit = d.edit;
    final edges = [for (final s in slots) _edge(s.card, view)];
    try {
      // Start hashing alongside the initial layout and the platform lookup.
      final (available, keys) = await (
        _disk.available(),
        compute(rasterKeys, [for (final (i, s) in slots.indexed) rasterContent(d, s.card, _appearance, edges[i])]),
      ).wait;
      if (!available || _disposed || d != _lesson || d.edit != edit) return;
      int cursor = 0;
      Future<void> load() async {
        while (cursor < slots.length && !_disposed) {
          final i = cursor++, slot = slots[i];
          if (!slot.loading || d.edit != edit) continue;
          final image = await _disk.read(keys[i], edges[i], () => _idle);
          if (image == null) continue;
          final cost = image.width * image.height * 4;
          if (_disposed ||
              !slot.loading ||
              d.edit != edit ||
              _bytes + cost > maxBytes ||
              slot.content != _RenderCardRaster._stamp(slot.card)) {
            image.dispose();
            continue;
          }
          _bytes += cost;
          slot.image = image;
          slot.loading = false;
          slot.repaint();
          for (final face in _faces) {
            if (identical(face.card, slot.card)) face.markNeedsPaint();
          }
        }
      }

      await Future.wait(List.generate(3, (_) => load()));
    } catch (_) {
      // A missing cache directory or unsupported codec is a cold open.
    } finally {
      for (final slot in slots) {
        slot.loading = false;
      }
      _warmNext();
      _schedule();
    }
  }

  // Encode only one retained image at a time. A new gesture leaves it
  // pending for the next quiet frame instead of starting more I/O.
  Future<void> _saveNext() async {
    if (_saving || !_idle || !_disk.enabled) return;
    _saving = true;
    try {
      await _disk.maintain(() => _idle);
      if (!_idle) return;
      for (final face in _faces) {
        if (!face._unsaved || face._image == null || !face._ready) continue;
        face._unsaved = false;
        final image = face._image!;
        final d = _lesson!;
        final edit = d.edit;
        bool valid() => _idle && d == _lesson && d.edit == edit && face.attached && face._image == image && face._ready;
        final edge = (face.size.longestSide * face._scale).round();
        final key = await compute(rasterKey, rasterContent(d, face.card, _appearance, edge));
        if (!valid()) {
          if (face._image == image) face._unsaved = true;
          break;
        }
        final copy = image.clone();
        try {
          final bytes = await copy.toByteData(format: ui.ImageByteFormat.png);
          if (valid() && bytes != null) {
            await _disk.write(key, bytes.buffer.asUint8List(), valid);
          }
          if (!valid() && face._image == image) face._unsaved = true;
        } finally {
          copy.dispose();
        }
        break;
      }
    } catch (_) {
      // Storage and encoder failures never invalidate the in-memory image.
    } finally {
      _saving = false;
      if (_idle && _faces.any((f) => f._unsaved && f._ready)) _schedule();
    }
  }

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
    _lookupFrames = 0;
    _warmNext();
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
      if (_disposed || _faces.isEmpty || !scope.mounted || scope.document == null) {
        return;
      }
      if (!_busy) {
        unawaited(_bakeNext());
        unawaited(_saveNext());
      }
    });
    binding.ensureVisualUpdate();
  }

  // A pen or scroll can end without the camera ever moving.
  void pointerEnded() {
    if (_timer != null) cameraChanged();
    _warmNext();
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
    final candidates = _faces.where((f) => f._ready).toList()
      ..sort((a, b) => a._priority(view).compareTo(b._priority(view)));
    // Fill holes before upgrading resolution. Reserve enough space for
    // both the fallback and the in-flight image, even on a full board.
    _RenderCardRaster? next;
    var scale = 1.0;
    for (final f in candidates) {
      final slot = _slots[f.card];
      if (slot != null && (slot.loading || slot.image != null)) continue;
      final size = f.size;
      final onScreen = view.overlaps(f.card.visualBounds);
      final edge = _edge(f.card, view);
      final ratio = edge / size.longestSide;
      if (f._image == null) {
        next = f;
        scale = ratio;
        break;
      }
      if (next == null && onScreen && !f._showing && (f._scale / ratio - 1).abs() > .28) {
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
      final image = await (debugCapture?.call(boundary, scale) ?? boundary.toImage(pixelRatio: scale));
      if (_disposed ||
          !next.attached ||
          generation != next._generation ||
          !next._ready ||
          _busy ||
          _bytes + image.width * image.height * 4 - next._cost > maxBytes ||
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
      next._unsaved = _slots.containsKey(next.card);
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
    for (final slot in _slots.values) {
      slot.dispose();
    }
    _slots.clear();
    settled.dispose();
  }
}

class _LessonCard extends ChangeNotifier {
  _LessonCard(this.pool, this.card, this.mounted)
    : content = _RenderCardRaster._stamp(card),
      loading = CardRasterPool.canCapture(card),
      _ink = pool._lesson!.inkChanges.paper(card.id) {
    _ink.addListener(invalidate);
  }

  final CardRasterPool pool;
  final StudyCard card;
  final Listenable _ink;
  final ready = ValueNotifier(false);
  bool mounted, loading;
  Record content;
  ui.Image? image;

  double priority(Rect view) =>
      (card.visualBounds.center - view.center).distanceSquared + (card.visualBounds.overlaps(view) ? 0 : 1e16);

  void repaint() => notifyListeners();

  void invalidate() {
    loading = false;
    content = _RenderCardRaster._stamp(card);
    final old = image;
    if (old == null) return;
    image = null;
    pool._bytes -= old.width * old.height * 4;
    old.dispose();
    repaint();
  }

  @override
  void dispose() {
    _ink.removeListener(invalidate);
    invalidate();
    ready.dispose();
    super.dispose();
  }
}

class _LessonPreview extends CustomPainter {
  _LessonPreview(this.slot, this.paper, this.ink) : super(repaint: slot);
  final _LessonCard slot;
  final Color paper, ink;

  @override
  void paint(Canvas canvas, Size size) {
    final card = slot.card;
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.rotate(card.rotation);
    final rect = Rect.fromCenter(center: Offset.zero, width: card.rect.width, height: card.rect.height);
    final image = slot.image;
    if (image != null) {
      canvas.drawImageRect(
        image,
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        rect,
        _RenderCardRaster._filter,
      );
    } else {
      final outline = RRect.fromRectAndRadius(rect, const Radius.circular(12));
      canvas.drawRRect(outline, Paint()..color = paper);
      canvas.drawRRect(
        outline,
        Paint()
          ..color = ink.withValues(alpha: .2)
          ..style = PaintingStyle.stroke,
      );
      canvas.clipRRect(outline, doAntiAlias: false);
      canvas.drawRect(
        Rect.fromLTWH(rect.left, rect.top, rect.width, rect.height.clamp(0, 38).toDouble()),
        Paint()..color = ink.withValues(alpha: .08),
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LessonPreview old) => old.slot != slot || old.paper != paper || old.ink != ink;
}

/// The real child remains laid out, hit-testable and accessible even when
/// the compositor uses its last idle image.
class CardRasterBoundary extends SingleChildRenderObjectWidget {
  CardRasterBoundary({super.key, required this.pool, required this.card, required Widget child})
    : super(
        child: RepaintBoundary(child: _CardContent(child: child)),
      );

  final CardRasterPool pool;
  final StudyCard card;

  @override
  RenderProxyBox createRenderObject(BuildContext context) => _RenderCardRaster(pool, card);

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
    if (attached) {
      (parent?.parent as _RenderCardRaster?)?.invalidate(paintOnly: true);
    }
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
  bool _scrolling = false, _unsaved = false;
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
        (owner.input.drawingPointer == null || owner.input.inkGesture.anchor != card.id) &&
        !owner.scene.runningAside(card);
  }

  bool get _ready => attached && hasSize && !size.isEmpty && !_failed && !_scrolling && _eligible && _painted;
  bool get _useImage =>
      _image != null &&
      _eligible &&
      (pool.moving ||
          !pool.scope.viewport.visibleWorld.overlaps(card.visualBounds) ||
          (pool.scope.document!.zoom * card.contentScale < .48 && !pool.scope.viewport.writing));

  double _priority(Rect view) {
    final bounds = card.visualBounds;
    return (bounds.center - view.center).distanceSquared + (bounds.overlaps(view) ? 0 : 1e16);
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
    _unsaved = false;
    image.dispose();
    if (_showing && attached) markNeedsPaint();
  }

  void invalidate({bool paintOnly = false}) {
    _failed = false;
    // A reader may request a second paint while attaching its controls.
    // The pending disk read has its own content and ink guards.
    if (_painted && !paintOnly) pool._slots[card]?.invalidate();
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
    final slot = pool._slots[card];
    final cached = slot?.image;
    if (cached != null && _image == null && _eligible && !_scrolling) {
      slot!.image = null;
      _image = cached;
      _scale = cached.width / size.width;
    }
    _showing = _useImage;
    if (_showing) {
      // A retained reader can be many screens away. Avoid submitting
      // invisible textures to the GPU as the camera zooms into a chapter.
      if (pool.scope.edits.transformSession == null && !pool.scope.viewport.visibleWorld.overlaps(card.visualBounds)) {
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
  const CameraInputGate({required this.contacts, required super.child, super.key});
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

/// Only plain values cross the isolate boundary. Never serialize the document
/// to render a card: saving prunes responses and includes the moving camera.
List<Object?> rasterContent(StudyDocument document, StudyCard card, String appearance, int edge) => [
  1, // PNG and renderer version
  appearance,
  edge,
  card.fields(),
  card.text, // Linked notes omit the text from their saved representation.
  card.rect.width,
  card.rect.height,
  document.paperScroll[card.id] ?? 0.0,
  for (final mark in document.inkOnCard(card.id)) [document.visible(mark.layer), mark.json()],
];

Object? _ordered(Object? value) {
  if (value is Map) {
    return {for (final key in value.keys.toList()..sort()) key: _ordered(value[key])};
  }
  if (value is List) return value.map(_ordered).toList();
  return value;
}

String rasterKey(List<Object?> fields) => sha256.convert(utf8.encode(jsonEncode(_ordered(fields)))).toString();

List<String> rasterKeys(List<List<Object?>> batch) => batch.map(rasterKey).toList();

/// A process-wide queue serializes the size check, eviction and publication
/// across notebooks. Cache failure must never prevent opening a notebook.
class CardRasterCache {
  static const limit = 128 * 1024 * 1024;
  static const _fileLimit = 12 * 1024 * 1024;
  static Future<void> _tail = Future.value();
  static final _name = RegExp(r'^[a-f0-9]{64}$');
  static const _signature = [137, 80, 78, 71, 13, 10, 26, 10];

  static Future<T?> _serial<T>(Future<T?> Function() operation) {
    final result = _tail.then((_) async {
      try {
        return await operation();
      } catch (_) {
        return null;
      }
    });
    _tail = result.then<void>((_) {});
    return result;
  }

  // There is deliberately no path argument or library-directory fallback.
  late final _temporary = getTemporaryDirectory();
  Future<Directory?> _root() async {
    final temporary = await _temporary;
    if (!temporary.isAbsolute) return null;
    final dir = Directory('${temporary.path}/coursive-card-rasters');
    final type = await FileSystemEntity.type(dir.path, followLinks: false);
    if (type == FileSystemEntityType.notFound || type == FileSystemEntityType.directory) {
      return dir;
    }
    return null;
  }

  bool enabled = false;

  Future<bool> available() async {
    final dir = await _root();
    enabled = dir != null;
    return dir != null && await dir.exists();
  }

  final _touch = <String>{}, _bad = <String>{};

  Future<ui.Image?> read(String key, int edge, bool Function() idle) async {
    if (!_name.hasMatch(key)) return null;
    final bytes = await _serial<Uint8List>(() async {
      final dir = await _root();
      if (dir == null) return null;
      final file = File('${dir.path}/$key.png');
      if (await FileSystemEntity.type(file.path, followLinks: false) != FileSystemEntityType.file) {
        return null;
      }
      final size = await file.length();
      if (size < 33 || size > _fileLimit) {
        _bad.add(key);
        return null;
      }
      return file.readAsBytes();
    });
    if (bytes == null) {
      if (_bad.isNotEmpty && idle()) await maintain(idle);
      return null;
    }
    ui.Codec? codec;
    try {
      final data = ByteData.sublistView(bytes);
      final w = data.getUint32(16), h = data.getUint32(20);
      if (w == 0 ||
          h == 0 ||
          w > edge + 1 ||
          h > edge + 1 ||
          (w < edge && h < edge) ||
          !listEquals(bytes.sublist(0, 8), _signature)) {
        throw const FormatException();
      }
      codec = await ui.instantiateImageCodec(bytes);
      if (codec.frameCount != 1) throw const FormatException();
      final image = (await codec.getNextFrame()).image;
      _touch.add(key);
      return image;
    } catch (_) {
      _bad.add(key);
      if (idle()) await maintain(idle);
      return null;
    } finally {
      codec?.dispose();
    }
  }

  Future<void> maintain(bool Function() idle) async {
    if (!idle() || (_touch.isEmpty && _bad.isEmpty)) return;
    await _serial<void>(() async {
      final dir = await _root();
      if (dir == null) return;
      for (final key in {..._bad, ..._touch}) {
        final file = File('${dir.path}/$key.png');
        final type = await FileSystemEntity.type(file.path, followLinks: false);
        if (!idle()) return;
        if (type == FileSystemEntityType.file) {
          if (_bad.contains(key)) {
            await file.delete();
          } else {
            await file.setLastModified(DateTime.now());
          }
        }
        _bad.remove(key);
        _touch.remove(key);
      }
    });
  }

  Future<void> write(String key, Uint8List png, bool Function() idle) async {
    if (!idle() || !_name.hasMatch(key) || png.isEmpty || png.length > _fileLimit) {
      return;
    }
    await _serial<void>(() async {
      final dir = await _root();
      if (dir == null || !idle()) return;
      await dir.create();
      final file = File('${dir.path}/$key.png');
      final tmp = File('${dir.path}/$key.tmp');
      // Other windows can have their own Dart engine. Hold a filesystem
      // lock until the temporary file has become part of the inventory.
      if (!idle()) return;
      final guard = File('${dir.path}/.lock');
      final type = await FileSystemEntity.type(guard.path, followLinks: false);
      if (!idle() || (type != FileSystemEntityType.notFound && type != FileSystemEntityType.file)) {
        return;
      }
      final lock = await guard.open(mode: FileMode.append);
      try {
        await lock.lock(FileLock.blockingExclusive);
        final files = <(File, FileStat)>[];
        var total = png.length;
        await for (final item in dir.list(followLinks: false)) {
          if (!idle()) return;
          if (item is! File || item.path.endsWith('/.lock')) continue;
          final stat = await item.stat();
          if (!idle()) return;
          if (item.path.endsWith('.tmp') || stat.size > _fileLimit || stat.size < 33) {
            await item.delete();
            continue;
          }
          total += stat.size;
          files.add((item, stat));
        }
        if (await FileSystemEntity.type(tmp.path, followLinks: false) != FileSystemEntityType.notFound) {
          return;
        }
        files.sort((a, b) => a.$2.modified.compareTo(b.$2.modified));
        for (final (victim, stat) in files) {
          if (total <= limit) break;
          if (!idle()) return;
          await victim.delete();
          total -= stat.size;
        }
        if (!idle()) return;
        await tmp.writeAsBytes(png, flush: true);
        if (!idle()) return;
        await tmp.rename(file.path);
        _bad.remove(key);
      } finally {
        await lock.close();
      }
    });
  }
}
