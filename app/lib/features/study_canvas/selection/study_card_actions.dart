import 'dart:async';
import 'dart:convert' show utf8;
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/api.dart';
import '../../../core/reference_navigation.dart';
import '../../../core/study_reference.dart';
import '../../../l10n/l10n.dart';
import '../../../theme/tokens.dart';
import '../../../widgets/states.dart';
import '../model/study_document.dart';
import '../model/study_geometry.dart';
import '../scope/canvas_config.dart';
import '../scope/canvas_ports.dart';
import 'canvas_action_menu.dart';
import 'canvas_actions.dart';

mixin StudyCardActions on EditingBase {
  static const _compactTarget = 44.0;

  @override
  Rect? compactActionRect(StudyDocument d, StudyCard card) {
    final bounds = card.visualBounds;
    if (card.isSection ||
        !compactCardControls(card.contentScale * d.zoom) ||
        canvasScope.scene.runningAside(card) ||
        card == textCard ||
        !card.onCanvas ||
        !d.visible(card.layer)) {
      return null;
    }
    final screen = Rect.fromPoints(bounds.topLeft * d.zoom + d.camera, bounds.bottomRight * d.zoom + d.camera);
    final viewport = Rect.fromLTRB(
      8,
      canvasScope.bars.topBarsBottom + 8,
      canvasScope.viewport.size.width - 8,
      canvasScope.viewport.size.height - 8,
    );
    if (!screen.overlaps(viewport)) return null;
    // The rotation handle is 46 dp from the edge and has a 22 dp radius.
    final anchor = canvasScope.tools.activeTool == StudyTool.pan
        ? screen
        : Rect.fromLTRB(screen.left, screen.top - 68, screen.right, screen.bottom + 22);
    final extra = canvasScope.desk.selectedBatch == null ? 0.0 : BatchUndoPill.width;
    final size = Size(_compactTarget * 2 + extra, _compactTarget);
    final at = studyFloatingPosition(anchor, viewport, selectionObstacles, size);
    return at == null ? null : at & size;
  }

  @override
  Widget compactActions(StudyDocument d, StudyCard card) {
    final r = canvasActions(canvasScope);
    final controls = [
      for (final a in r.actions)
        if (a.id == 'canvas/center' || a.id == 'canvas/read') a,
    ];
    if (controls.isEmpty) return const SizedBox.shrink();
    return AnimatedBuilder(
      animation: canvasScope.viewport.cameraRevision,
      builder: (_, child) {
        final rect = compactActionRect(d, card);
        return rect == null ? const SizedBox.shrink() : Positioned.fromRect(rect: rect, child: child!);
      },
      child: Listener(
        key: compactActionsKey,
        onPointerDown: (e) => canvasScope.input.contacts.controlPointers.add(e.pointer),
        onPointerUp: (e) => canvasScope.input.contacts.controlPointers.remove(e.pointer),
        onPointerCancel: (e) => canvasScope.input.contacts.controlPointers.remove(e.pointer),
        child: Material(
          key: const ValueKey('study-compact-actions'),
          color: chrome.paper,
          shape: StadiumBorder(side: BorderSide(color: chrome.line)),
          elevation: 2,
          shadowColor: chrome.shadow,
          child: Row(
            children: [
              if (canvasScope.desk.selectedBatch case final task?) BatchUndoPill(canvasScope, task),
              for (final a in controls)
                SizedBox.square(
                  dimension: _compactTarget,
                  child: IconButton(
                    tooltip: a.label,
                    padding: EdgeInsets.zero,
                    icon: Icon(a.icon, size: 19, color: chrome.paperInk),
                    onPressed: () => unawaited(r.execute(a.id)),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  // Crop original image pixels independently of the card's canvas transform.
  // A new asset preserves the source image and ink that references its frame.
  @override
  Future<void> cropCardImage(StudyCard card, {required bool free}) async {
    final d = document!, edit = d.edit;
    checkSelectionEdit(d, edit);
    final bytes = await widget.api.studyImageBytes(card.path);
    checkSelectionEdit(d, edit);
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    final ui.Image image;
    try {
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      try {
        final maxSide = math.max(descriptor.width, descriptor.height);
        final scale = math.min(1.0, 4096 / maxSide);
        final codec = await descriptor.instantiateCodec(
          targetWidth: math.max(1, (descriptor.width * scale).round()),
          targetHeight: math.max(1, (descriptor.height * scale).round()),
        );
        try {
          image = (await codec.getNextFrame()).image;
        } finally {
          codec.dispose();
        }
      } finally {
        descriptor.dispose();
      }
    } finally {
      buffer.dispose();
    }
    try {
      checkSelectionEdit(d, edit);
      if (!context.mounted) return;
      final points = await showDialog<List<Offset>>(
        context: context,
        builder: (_) => _CardCropDialog(image: image, free: free),
      );
      if (points == null || !mounted) return;
      checkSelectionEdit(d, edit);
      final cropped = await _renderCardCrop(image, points, free: free);
      checkSelectionEdit(d, edit);
      final filename = 'crop-${studyId()}.png';
      final out = await widget.api.importStudyAsset(widget.canvasId, filename, Stream.value(cropped), cropped.length);
      checkSelectionEdit(d, edit);
      final copy = StudyCard.fromJson((out['objects'] as List).single as Map);
      copy
        ..title = card.title
        ..layer = d.activeLayer
        ..rotation = StudyCardTransform(card).angle
        ..rect = canvasScope.drawer.placeNear(card.visualBounds, copy.rect.size);
      d.checkpoint();
      d.cards.add(copy);
      selection
        ..clear()
        ..add(copy.id);
      d.changed();
    } finally {
      image.dispose();
    }
  }
}

Path _cropPath(List<Offset> points, Size size, bool free) {
  final scaled = [for (final p in points) Offset(p.dx * size.width, p.dy * size.height)];
  return free ? (Path()..addPolygon(scaled, true)) : (Path()..addRect(Rect.fromPoints(scaled.first, scaled.last)));
}

Future<Uint8List> _renderCardCrop(ui.Image image, List<Offset> region, {required bool free}) async {
  final size = Size(image.width.toDouble(), image.height.toDouble());
  final path = _cropPath(region, size, free);
  final bounds = path.getBounds();
  final left = bounds.left.floor(), top = bounds.top.floor();
  final width = bounds.right.ceil() - left, height = bounds.bottom.ceil() - top;
  final recorder = ui.PictureRecorder();
  Canvas(recorder)
    ..translate(-left.toDouble(), -top.toDouble())
    ..clipPath(path)
    ..drawImage(image, Offset.zero, Paint());
  final picture = recorder.endRecording();
  try {
    final result = await picture.toImage(width, height);
    try {
      final bytes = await result.toByteData(format: ui.ImageByteFormat.png);
      return bytes!.buffer.asUint8List();
    } finally {
      result.dispose();
    }
  } finally {
    picture.dispose();
  }
}

class _CardCropDialog extends StatefulWidget {
  const _CardCropDialog({required this.image, required this.free});
  final ui.Image image;
  final bool free;

  @override
  State<_CardCropDialog> createState() => _CardCropDialogState();
}

class _CardCropDialogState extends State<_CardCropDialog> {
  List<Offset> _points = [];
  bool _drawing = false;

  Offset _unit(Offset point, Size size) =>
      Offset((point.dx / size.width).clamp(0.0, 1.0), (point.dy / size.height).clamp(0.0, 1.0));

  @override
  Widget build(BuildContext context) {
    final img = widget.image, free = widget.free;
    final viewport = MediaQuery.sizeOf(context);
    final size = applyBoxFit(
      BoxFit.contain,
      Size(img.width.toDouble(), img.height.toDouble()),
      Size(math.min(640, viewport.width * .7), math.min(540, viewport.height * .6)),
    ).destination;
    final path = _points.length < (free ? 3 : 2) ? null : _cropPath(_points, size, free);
    final bounds = path?.getBounds();
    return AlertDialog(
      title: Text(free ? l10n.studyCropFreehand : l10n.studyCropRectangle),
      content: SizedBox.fromSize(
        size: size,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          dragStartBehavior: DragStartBehavior.down,
          onPanStart: (event) => setState(() {
            _points = [_unit(event.localPosition, size)];
            _drawing = true;
          }),
          onPanUpdate: (event) => setState(() {
            final p = _unit(event.localPosition, size);
            if (!free) {
              _points = [_points.first, p];
            } else if ((_points.last - p).distance > .002 && _points.length < 2000) {
              _points.add(p);
            }
          }),
          onPanEnd: (_) => setState(() => _drawing = false),
          onPanCancel: () => setState(() {
            _drawing = false;
            _points = [];
          }),
          child: CustomPaint(
            key: const ValueKey('study-card-crop-image'),
            foregroundPainter: path == null ? null : _CardCropOverlay(path),
            child: RawImage(image: img, fit: BoxFit.fill),
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.commonCancel)),
        FilledButton(
          onPressed: !_drawing && bounds != null && bounds.width >= 6 && bounds.height >= 6
              ? () => Navigator.pop(context, _points)
              : null,
          child: Text(l10n.studyCropKeepCopy),
        ),
      ],
    );
  }
}

class _CardCropOverlay extends CustomPainter {
  const _CardCropOverlay(this.path);
  final Path path;

  @override
  void paint(Canvas canvas, Size size) {
    final shade = Path()..fillType = PathFillType.evenOdd;
    shade
      ..addRect(Offset.zero & size)
      ..addPath(path, Offset.zero);
    canvas.drawPath(shade, Paint()..color = Colors.black45);
    canvas.drawPath(
      path,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
  }

  @override
  bool shouldRepaint(_CardCropOverlay old) => old.path != path;
}

mixin StudyCardFork on EditingBase {
  @override
  String get canvasId => widget.canvasId;

  @override
  Future<void> forkCard() async {
    final hit = await showDialog<Map>(
      context: context,
      builder: (_) => _CardPicker(api: widget.api, canvas: canvasId),
    );
    final d = document;
    if (hit == null || !mounted || d == null) return;
    if (!d.canAddObjects()) {
      toast(l10n.studyCardLimit, kind: ToastKind.warning);
      return;
    }
    try {
      final result = await widget.api.forkCard(canvasId, hit['canvas_id'] as String, hit['card_id'] as String);
      if (!mounted || document != d) return;
      if (!d.editable(d.activeLayer)) {
        throw StateError(l10n.studyLayerUnavailable);
      }
      final rows = (result['objects'] as List).cast<Map>();
      final ink = (result['strokes'] as List? ?? []).cast<Map>();
      if (rows.length != 1) throw const FormatException();
      if (!d.canAddObjects()) {
        toast(l10n.studyCardLimit, kind: ToastKind.warning);
        return;
      }
      if (d.strokes.length + ink.length > 29000) {
        toast(l10n.studyInkLimit, kind: ToastKind.warning);
        return;
      }
      final ids = <String>{};
      void reserve(Object? id) {
        if (id is! String ||
            id.isEmpty ||
            utf8.encode(id).length > 100 ||
            id.contains(RegExp(r'[/\\\x00]')) ||
            !ids.add(id) ||
            d.cardById(id) != null ||
            d.strokeById(id) != null ||
            d.connectionById(id) != null ||
            d.pluginById(id) != null) {
          throw const FormatException();
        }
      }

      // Decode the whole response before taking a checkpoint. A broken final
      // stroke must not leave a card or a prefix of its annotations behind.
      reserve(rows.single['id']);
      final card = StudyCard.fromJson({...rows.single, 'layer': d.activeLayer});
      final delta = canvasScope.viewport.visibleWorld.center - card.rect.center;
      final attached = <StudyStroke>[];
      var points = d.inkPointCount;
      for (final row in ink) {
        reserve(row['id']);
        final samples = row['points'];
        if (samples is! List || samples.isEmpty) throw const FormatException();
        points += samples.length;
        if (points > StudyDocument.maxInkPoints) {
          toast(l10n.studyInkLimit, kind: ToastKind.warning);
          return;
        }
        final s = StudyStroke.fromJson({...row, 'layer': d.activeLayer});
        if (s.anchor != card.id ||
            s.width <= 0 ||
            s.space == InkSpace.world && s.width < StudyStroke.minWidth ||
            s.width > StudyStroke.maxWidth ||
            !s.width.isFinite ||
            s.tool != 'pen' && s.tool != 'highlighter') {
          throw const FormatException();
        }
        attached.add(
          s.space != InkSpace.world ? s : s.withPoints([for (final p in s.points) InkPoint(p.p + delta, p.pressure)]),
        );
      }
      card.rect = card.rect.shift(delta);
      d.checkpoint();
      d.cards.add(card);
      d.strokes.addAll(attached);
      selection
        ..clear()
        ..add(card.id);
      d.changed();
    } catch (e) {
      if (mounted) {
        final reason = e is FormatException || e is TypeError || e is RangeError ? l10n.studyForkInvalid : errorText(e);
        toast(l10n.studyForkCardFailed(reason), kind: ToastKind.error);
      }
    }
  }

  @override
  void openOrigin(StudyOrigin origin) => openRef(context, CanvasRef(origin.canvasId, origin.cardId));
}

/// Finds a card on another canvas; pops with its search hit.
class _CardPicker extends StatefulWidget {
  const _CardPicker({required this.api, required this.canvas});
  final Api api;
  final String canvas;
  @override
  State<_CardPicker> createState() => _CardPickerState();
}

class _CardPickerState extends State<_CardPicker> {
  List<Map> hits = [];
  bool loading = false, failed = false;
  String query = '';
  int version = 0;
  Timer? debounce;

  void search(String q) {
    final token = ++version;
    debounce?.cancel();
    setState(() {
      query = q.trim();
      hits = [];
      failed = false;
      loading = q.trim().isNotEmpty;
    });
    if (!loading) return;
    debounce = Timer(const Duration(milliseconds: 180), () async {
      try {
        final rows = (await widget.api.unifiedSearch(q, canvasId: widget.canvas) as List)
            .cast<Map>()
            .where((h) => h['kind'] == 'card' && h['canvas_id'] != widget.canvas)
            .toList();
        if (mounted && token == version) {
          setState(() {
            hits = rows;
            loading = false;
          });
        }
      } catch (_) {
        if (mounted && token == version) {
          setState(() {
            failed = true;
            loading = false;
          });
        }
      }
    });
  }

  @override
  void dispose() {
    debounce?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(l10n.studyForkCard),
    content: SizedBox(
      width: 480,
      height: 420,
      child: Column(
        children: [
          TextField(
            autofocus: true,
            decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: l10n.studyForkCardHint),
            onChanged: search,
          ),
          const SizedBox(height: Space.sm),
          Expanded(
            child: loading
                ? const Center(child: CircularProgressIndicator())
                : failed
                ? Center(child: Text(l10n.commonFailed))
                : hits.isEmpty && query.isNotEmpty
                ? Center(child: Text(l10n.readerNoMatches))
                : ListView(
                    children: [
                      for (final h in hits)
                        ListTile(
                          leading: const Icon(Icons.gesture),
                          title: Text(h['title'] as String? ?? '', maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text(
                            [
                              h['canvas_title'] as String? ?? '',
                              (h['snippet'] as String? ?? '').trim(),
                            ].where((s) => s.isNotEmpty).join(' · '),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onTap: () => Navigator.pop(context, h),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    ),
    actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.commonCancel))],
  );
}

mixin StudyCardMemory on EditingBase {
  @override
  Future<void> editCardMemory(StudyCard card) async {
    final Map memory;
    try {
      memory =
          (((await widget.api.canvasMemory(canvasId) as Map)['cards'] as Map?)?[card.id] ?? const <dynamic, dynamic>{})
              as Map<dynamic, dynamic>;
    } catch (e) {
      if (mounted) toast(l10n.commonActionFailed(errorText(e)), kind: ToastKind.error);
      return;
    }
    if (!context.mounted) return;
    final changes = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _CardMemoryDialog(title: card.title, memory: memory),
    );
    if (changes == null || changes.isEmpty || !mounted) return;
    try {
      await widget.api.patchCardMemory(canvasId, card.id, changes);
      if (mounted && changes.containsKey('mastery')) await canvasScope.evidence.refreshMastery();
    } catch (e) {
      if (mounted) toast(l10n.commonSaveFailed(errorText(e)), kind: ToastKind.error);
    }
  }
}

class _CardMemoryDialog extends StatefulWidget {
  const _CardMemoryDialog({required this.title, required this.memory});
  final String title;
  final Map memory;
  @override
  State<_CardMemoryDialog> createState() => _CardMemoryDialogState();
}

class _CardMemoryDialogState extends State<_CardMemoryDialog> {
  late final summary = TextEditingController(text: widget.memory['summary'] as String? ?? '');
  late final questions = TextEditingController(text: (widget.memory['open_questions'] as List? ?? []).join('\n'));
  late String mastery = widget.memory['mastery'] as String? ?? '';

  @override
  void dispose() {
    summary.dispose();
    questions.dispose();
    super.dispose();
  }

  Map<String, dynamic> changes() {
    final asked = questions.text.split('\n').map((q) => q.trim()).where((q) => q.isNotEmpty).toList();
    return {
      if (summary.text.trim() != (widget.memory['summary'] ?? '')) 'summary': summary.text.trim(),
      if (mastery != (widget.memory['mastery'] ?? '')) 'mastery': mastery,
      if (!listEquals(asked, [...(widget.memory['open_questions'] as List? ?? [])])) 'open_questions': asked,
    };
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(l10n.studyCardMemory),
    content: SizedBox(
      width: 440,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(widget.title, style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: Space.xs),
            Text(l10n.studyCardMemoryHint, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: Space.md),
            TextField(
              controller: summary,
              maxLines: 3,
              maxLength: 2000,
              decoration: InputDecoration(labelText: l10n.studyCardMemorySummary),
            ),
            const SizedBox(height: Space.sm),
            Text(l10n.studyCardMemoryMastery, style: Theme.of(context).textTheme.labelMedium),
            const SizedBox(height: Space.xs),
            SegmentedButton<String>(
              showSelectedIcon: false,
              segments: [
                for (final (value, label) in [
                  ('', l10n.studyMasteryNone),
                  ('learning', l10n.studyMasteryLearning),
                  ('review', l10n.studyMasteryReview),
                  ('mastered', l10n.studyMasteryMastered),
                ])
                  ButtonSegment(value: value, label: Text(label)),
              ],
              selected: {mastery},
              onSelectionChanged: (v) => setState(() => mastery = v.first),
            ),
            const SizedBox(height: Space.md),
            TextField(
              controller: questions,
              minLines: 2,
              maxLines: 5,
              decoration: InputDecoration(labelText: l10n.studyCardMemoryQuestions),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.commonCancel)),
      FilledButton(onPressed: () => Navigator.pop(context, changes()), child: Text(l10n.commonSave)),
    ],
  );
}
