import 'dart:async';
import 'dart:math' as math;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as path;
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/format.dart';
import '../../l10n/l10n.dart';
import '../../theme/tokens.dart';
import '../../widgets/horizontal_scroller.dart';
import '../../widgets/states.dart';
import '../library/notebooks.dart';

Future<void> importCanvasFiles(BuildContext context, List<XFile> files) async {
  if (files.isEmpty) return;
  final bundles = files
      .where((file) => path.extension(file.name).toLowerCase() == '.coursive')
      .toList();
  if (bundles.isNotEmpty) {
    final api = context.read<AppState>().api;
    for (final file in bundles) {
      final canvas =
          await api.importCanvasBundle(file.openRead(), await file.length())
              as Map;
      if (!context.mounted) return;
      await openNotebook(
        context,
        canvas['id'] as String,
        canvas['title'] as String,
        files: identical(file, bundles.last)
            ? files.where((f) => !bundles.contains(f)).toList()
            : [],
      );
      if (!context.mounted) return;
    }
    return;
  }
  final title = path.basenameWithoutExtension(files.first.name);
  await startCanvas(
    context,
    title: title.characters.take(100).toString(),
    files: files,
  );
}

class CanvasGrid extends StatefulWidget {
  const CanvasGrid({super.key});
  @override
  State<CanvasGrid> createState() => _CanvasGridState();
}

class _CanvasGridState extends State<CanvasGrid> {
  var working = false;
  var hovering = false;
  late Future<List> canvases;
  StreamSubscription? events;

  Future<List> load() async =>
      (await context.read<AppState>().api.listCanvases() as List?) ?? [];

  @override
  void initState() {
    super.initState();
    canvases = load();
    events = context.read<AppState>().events.listen((e) {
      if ([
        'canvas_changed',
        'sync_done',
        'notes_changed',
        'lecture_changed',
      ].contains(e['type'])) {
        refresh();
      }
    });
  }

  void refresh() {
    if (mounted) {
      setState(() {
        canvases = load();
      });
    }
  }

  Future<void> _importFiles(List<XFile> files) async {
    if (working || files.isEmpty) return;
    setState(() => working = true);
    try {
      await importCanvasFiles(context, files);
    } catch (e) {
      if (mounted) showSnack(context, '$e');
    } finally {
      if (mounted) {
        setState(() => working = false);
        refresh();
      }
    }
  }

  Future<void> _togglePin(Map item) async {
    final id = item['id'] as String;
    final pinned = item['pinned'] == true;
    try {
      await context.read<AppState>().api.patchCanvas(id, {'pinned': !pinned});
      refresh();
    } catch (e) {
      if (mounted) showSnack(context, '$e');
    }
  }

  Future<void> _rename(Map item) async {
    final id = item['id'] as String;
    final ctl = TextEditingController(text: '${item['title'] ?? ''}');
    final next = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(l10n.commonRename),
        content: TextField(
          controller: ctl,
          autofocus: true,
          maxLength: 100,
          onSubmitted: (v) => Navigator.pop(c, v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: Text(l10n.commonCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, ctl.text.trim()),
            child: Text(l10n.commonSave),
          ),
        ],
      ),
    );
    ctl.dispose();
    if (!mounted || next == null || next.isEmpty || next == item['title']) {
      return;
    }
    try {
      await context.read<AppState>().api.patchCanvas(id, {'title': next});
      refresh();
    } catch (e) {
      if (mounted) showSnack(context, '$e');
    }
  }

  Future<void> _delete(Map item) async {
    final id = item['id'] as String;
    final title = '${item['title'] ?? l10n.canvasUntitled}';
    final isLecture = item['kind'] == 'lecture';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(l10n.canvasDeleteTitle),
        content: Text(
          isLecture
              ? l10n.canvasDeleteLectureBody(title)
              : l10n.canvasDeleteBody(title),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(l10n.commonCancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(c).colorScheme.error,
              foregroundColor: Theme.of(c).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(c, true),
            child: Text(l10n.commonDelete),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    try {
      await context.read<AppState>().api.deleteCanvas(id);
      refresh();
    } catch (e) {
      if (mounted) showSnack(context, '$e');
    }
  }

  @override
  void dispose() {
    events?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return DropTarget(
      onDragEntered: (_) => setState(() => hovering = true),
      onDragExited: (_) => setState(() => hovering = false),
      onDragDone: (detail) {
        setState(() => hovering = false);
        if (detail.files.isNotEmpty) _importFiles(detail.files);
      },
      child: AnimatedContainer(
        duration: Motion.short4,
        decoration: hovering
            ? BoxDecoration(
                color: cs.primaryContainer.withValues(alpha: 0.28),
                borderRadius: BorderRadius.circular(Corners.lg),
              )
            : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.canvasDesk, style: tt.titleLarge),
            const SizedBox(height: Space.md),
            FutureBuilder<List>(
              future: canvases,
              builder: (context, snap) {
                final items = [null, ...?snap.data];
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      height: 168,
                      child: HorizontalScroller(
                        builder: (controller) => ListView.separated(
                          controller: controller,
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          itemCount: items.length,
                          separatorBuilder: (_, _) =>
                              const SizedBox(width: Space.md),
                          itemBuilder: (context, i) {
                            final item = items[i];
                            return SizedBox(
                              width: 210,
                              height: 164,
                              child: item == null
                                  ? _NewCanvasCard(
                                      hovering: hovering,
                                      working: working,
                                      onTap: () async {
                                        await startCanvas(context);
                                        refresh();
                                      },
                                    )
                                  : _CanvasPreviewCard(
                                      item: item as Map,
                                      app: app,
                                      onTap: () async {
                                        await openCanvasSummary(context, item);
                                        refresh();
                                      },
                                      onPin: () => _togglePin(item),
                                      onRename: () => _rename(item),
                                      onDelete: () => _delete(item),
                                    ),
                            );
                          },
                        ),
                      ),
                    ),
                    if (snap.hasError)
                      Padding(
                        padding: const EdgeInsets.only(top: Space.sm),
                        child: TextButton.icon(
                          onPressed: refresh,
                          icon: const Icon(Icons.refresh_rounded, size: 16),
                          label: Text(l10n.commonRetry),
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _NewCanvasCard extends StatefulWidget {
  const _NewCanvasCard({
    required this.hovering,
    required this.working,
    required this.onTap,
  });
  final bool hovering;
  final bool working;
  final VoidCallback onTap;

  @override
  State<_NewCanvasCard> createState() => _NewCanvasCardState();
}

class _NewCanvasCardState extends State<_NewCanvasCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final active = _hover || widget.hovering;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: CustomPaint(
        foregroundPainter: _DashedRRectPainter(
          color: cs.primary.withValues(alpha: active ? 0.55 : 0.28),
          radius: Corners.lg,
        ),
        child: Material(
          color: active
              ? cs.primaryContainer.withValues(alpha: 0.42)
              : cs.surfaceContainerLow.withValues(alpha: 0.72),
          borderRadius: BorderRadius.circular(Corners.lg),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: widget.working ? null : widget.onTap,
            child: Padding(
              padding: const EdgeInsets.all(Space.md),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: cs.primaryContainer,
                      shape: BoxShape.circle,
                    ),
                    child: widget.working
                        ? Padding(
                            padding: const EdgeInsets.all(10),
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: cs.onPrimaryContainer,
                            ),
                          )
                        : Icon(
                            Icons.add_rounded,
                            color: cs.onPrimaryContainer,
                            size: 22,
                          ),
                  ),
                  const SizedBox(height: Space.sm),
                  Text(
                    l10n.canvasStartNew,
                    style: tt.titleSmall?.copyWith(
                      color: cs.primary,
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    l10n.canvasDropOrBlank,
                    style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CanvasPreviewCard extends StatefulWidget {
  const _CanvasPreviewCard({
    required this.item,
    required this.app,
    required this.onTap,
    required this.onPin,
    required this.onRename,
    required this.onDelete,
  });
  final Map item;
  final AppState app;
  final VoidCallback onTap;
  final VoidCallback onPin;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  @override
  State<_CanvasPreviewCard> createState() => _CanvasPreviewCardState();
}

class _CanvasPreviewCardState extends State<_CanvasPreviewCard> {
  bool _hover = false;

  void _handleAction(String action) {
    switch (action) {
      case 'pin':
        widget.onPin();
      case 'rename':
        widget.onRename();
      case 'delete':
        widget.onDelete();
    }
  }

  Future<void> _showContextMenu(BuildContext context, Offset globalPos) async {
    final pinned = widget.item['pinned'] == true;
    final cs = Theme.of(context).colorScheme;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final action = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        globalPos & const Size(1, 1),
        Offset.zero & overlay.size,
      ),
      items: [
        PopupMenuItem(
          value: 'pin',
          child: Row(
            children: [
              Icon(
                pinned ? Icons.push_pin_outlined : Icons.push_pin_rounded,
                size: 18,
              ),
              const SizedBox(width: Space.sm),
              Text(pinned ? l10n.canvasUnpin : l10n.canvasPin),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'rename',
          child: Row(
            children: [
              const Icon(Icons.edit_outlined, size: 18),
              const SizedBox(width: Space.sm),
              Text(l10n.commonRename),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'delete',
          child: Row(
            children: [
              Icon(Icons.delete_outline_rounded, size: 18, color: cs.error),
              const SizedBox(width: Space.sm),
              Text(l10n.commonDelete, style: TextStyle(color: cs.error)),
            ],
          ),
        ),
      ],
    );
    if (action != null) _handleAction(action);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final item = widget.item;
    final title = '${item['title'] ?? l10n.canvasUntitled}';
    final cardCount = item['card_count'] as int? ?? 0;
    final drafts = item['pending_drafts'] as int? ?? 0;
    final pinned = item['pinned'] == true;
    final isLecture = item['kind'] == 'lecture';
    final packNames = [
      for (final id in (item['pack_ids'] as List?) ?? const [])
        widget.app.course('$id')?.title ?? '$id',
    ];
    final lastOpened = (item['last_opened_at'] as num?)?.toInt() ?? 0;
    final updated = (item['updated_at'] as num?)?.toInt() ?? 0;
    final updatedSec = lastOpened > 0 ? lastOpened : updated;
    final updatedLabel = updatedSec > 0
        ? fmtRelative(DateTime.fromMillisecondsSinceEpoch(updatedSec * 1000))
        : '';
    final leftMeta = packNames.isNotEmpty
        ? packNames.first
        : l10n.canvasCardCount(cardCount);
    final seed = title.hashCode.abs();

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onSecondaryTapUp: (d) => _showContextMenu(context, d.globalPosition),
        child: AnimatedContainer(
          duration: Motion.short4,
          decoration: BoxDecoration(
            color: cs.surfaceContainerLowest,
            borderRadius: BorderRadius.circular(Corners.lg),
            border: Border.all(
              color: _hover
                  ? cs.primary.withValues(alpha: 0.36)
                  : cs.outlineVariant.withValues(alpha: 0.55),
            ),
            boxShadow: _hover
                ? [
                    BoxShadow(
                      color: cs.shadow.withValues(alpha: 0.08),
                      blurRadius: 16,
                      offset: const Offset(0, 6),
                    ),
                  ]
                : null,
          ),
          clipBehavior: Clip.antiAlias,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: widget.onTap,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    height: 92,
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: CustomPaint(
                            painter: _MiniCanvasThumbPainter(
                              bg: cs.surfaceContainerLow.withValues(alpha: 0.55),
                              dot: cs.outlineVariant.withValues(alpha: 0.45),
                              cardFill: cs.surfaceContainerLowest,
                              cardBorder: cs.outlineVariant.withValues(
                                alpha: 0.65,
                              ),
                              accent: isLecture
                                  ? cs.tertiaryContainer
                                  : cs.primaryContainer,
                              accentLine: isLecture ? cs.tertiary : cs.primary,
                              cardCount: cardCount,
                              seed: seed,
                            ),
                          ),
                        ),
                        if (pinned)
                          Positioned(
                            top: Space.xs + 2,
                            left: Space.xs + 2,
                            child: Container(
                              padding: const EdgeInsets.all(4),
                              decoration: BoxDecoration(
                                color: cs.surfaceContainerLowest.withValues(
                                  alpha: 0.9,
                                ),
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                Icons.push_pin_rounded,
                                size: 12,
                                color: cs.primary,
                              ),
                            ),
                          ),
                        if (drafts > 0 && !_hover)
                          Positioned(
                            top: Space.xs + 2,
                            right: Space.xs + 2,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: cs.tertiaryContainer,
                                borderRadius: BorderRadius.circular(
                                  Corners.full,
                                ),
                              ),
                              child: Text(
                                l10n.canvasDraftCount(drafts),
                                style: tt.labelSmall?.copyWith(
                                  color: cs.onTertiaryContainer,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        Positioned(
                          top: Space.xs,
                          right: Space.xs,
                          child: AnimatedOpacity(
                            opacity: _hover ? 1 : 0,
                            duration: Motion.short3,
                            child: IgnorePointer(
                              ignoring: !_hover,
                              child: Material(
                                color: cs.surfaceContainerLowest.withValues(
                                  alpha: 0.92,
                                ),
                                shape: const CircleBorder(),
                                clipBehavior: Clip.antiAlias,
                                child: PopupMenuButton<String>(
                                  padding: EdgeInsets.zero,
                                  iconSize: 18,
                                  constraints: const BoxConstraints(
                                    minWidth: 28,
                                    minHeight: 28,
                                  ),
                                  onSelected: _handleAction,
                                  itemBuilder: (_) => [
                                    PopupMenuItem(
                                      value: 'pin',
                                      child: Row(
                                        children: [
                                          Icon(
                                            pinned
                                                ? Icons.push_pin_outlined
                                                : Icons.push_pin_rounded,
                                            size: 18,
                                          ),
                                          const SizedBox(width: Space.sm),
                                          Text(
                                            pinned
                                                ? l10n.canvasUnpin
                                                : l10n.canvasPin,
                                          ),
                                        ],
                                      ),
                                    ),
                                    PopupMenuItem(
                                      value: 'rename',
                                      child: Row(
                                        children: [
                                          const Icon(
                                            Icons.edit_outlined,
                                            size: 18,
                                          ),
                                          const SizedBox(width: Space.sm),
                                          Text(l10n.commonRename),
                                        ],
                                      ),
                                    ),
                                    PopupMenuItem(
                                      value: 'delete',
                                      child: Row(
                                        children: [
                                          Icon(
                                            Icons.delete_outline_rounded,
                                            size: 18,
                                            color: cs.error,
                                          ),
                                          const SizedBox(width: Space.sm),
                                          Text(
                                            l10n.commonDelete,
                                            style: TextStyle(color: cs.error),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                  icon: Icon(
                                    Icons.more_horiz_rounded,
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (cardCount > 0)
                          Positioned(
                            bottom: Space.xs + 2,
                            right: Space.xs + 2,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: cs.surfaceContainerLowest.withValues(
                                  alpha: 0.9,
                                ),
                                borderRadius: BorderRadius.circular(Corners.sm),
                                border: Border.all(
                                  color: cs.outlineVariant.withValues(
                                    alpha: 0.4,
                                  ),
                                ),
                              ),
                              child: Text(
                                l10n.canvasCardCount(cardCount),
                                style: tt.labelSmall?.copyWith(
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Divider(
                    height: 1,
                    thickness: 1,
                    color: cs.outlineVariant.withValues(alpha: 0.35),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: Space.md,
                        vertical: Space.sm,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            title,
                            style: tt.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 3),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  leftMeta,
                                  style: tt.bodySmall?.copyWith(
                                    color: cs.onSurfaceVariant,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (updatedLabel.isNotEmpty) ...[
                                const SizedBox(width: Space.xs),
                                Text(
                                  updatedLabel,
                                  style: tt.bodySmall?.copyWith(
                                    color: cs.onSurfaceVariant.withValues(
                                      alpha: 0.85,
                                    ),
                                  ),
                                  maxLines: 1,
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DashedRRectPainter extends CustomPainter {
  _DashedRRectPainter({required this.color, required this.radius});
  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = RRect.fromRectAndRadius(
      (Offset.zero & size).deflate(0.75),
      Radius.circular(radius),
    );
    final path = Path()..addRRect(rrect);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3;
    const dash = 5.0;
    const gap = 4.0;
    for (final metric in path.computeMetrics()) {
      var dist = 0.0;
      while (dist < metric.length) {
        final next = math.min(dist + dash, metric.length);
        canvas.drawPath(metric.extractPath(dist, next), paint);
        dist += dash + gap;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedRRectPainter o) =>
      o.color != color || o.radius != radius;
}

class _MiniCanvasThumbPainter extends CustomPainter {
  _MiniCanvasThumbPainter({
    required this.bg,
    required this.dot,
    required this.cardFill,
    required this.cardBorder,
    required this.accent,
    required this.accentLine,
    required this.cardCount,
    required this.seed,
  });
  final Color bg, dot, cardFill, cardBorder, accent, accentLine;
  final int cardCount, seed;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = bg);
    final dotPaint = Paint()..color = dot;
    for (var x = 10.0; x < size.width; x += 14) {
      for (var y = 10.0; y < size.height; y += 14) {
        canvas.drawCircle(Offset(x, y), 1.0, dotPaint);
      }
    }
    final fill = Paint()..color = cardFill;
    final border = Paint()
      ..color = cardBorder
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final bar = Paint()..color = accent;
    final stroke = Paint()
      ..color = accentLine.withValues(alpha: 0.45)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;

    final variant = seed % 3;
    final leftCard = RRect.fromRectAndRadius(
      Rect.fromLTWH(14, 14, size.width * 0.36, 44),
      const Radius.circular(6),
    );
    canvas.drawRRect(leftCard, fill);
    canvas.drawRRect(leftCard, border);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(20, 22, size.width * 0.2, 5),
        const Radius.circular(2.5),
      ),
      bar,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(20, 32, size.width * 0.25, 4),
        const Radius.circular(2),
      ),
      Paint()..color = dot,
    );

    if (cardCount > 1 || variant != 2) {
      final rightCard = RRect.fromRectAndRadius(
        Rect.fromLTWH(
          size.width * 0.56,
          variant == 0 ? 18 : 26,
          size.width * 0.32,
          36,
        ),
        const Radius.circular(6),
      );
      canvas.drawRRect(rightCard, Paint()..color = accent.withValues(alpha: 0.5));
      canvas.drawRRect(rightCard, border);

      final link = Path()
        ..moveTo(leftCard.right + 2, leftCard.center.dy)
        ..cubicTo(
          leftCard.right + 14,
          leftCard.center.dy,
          rightCard.left - 14,
          rightCard.center.dy,
          rightCard.left - 2,
          rightCard.center.dy,
        );
      canvas.drawPath(link, stroke);
    }

    if (variant == 0 || cardCount > 3) {
      final ink = Path()
        ..moveTo(18, size.height - 16)
        ..quadraticBezierTo(
          size.width * 0.34,
          size.height - 26,
          size.width * 0.54,
          size.height - 14,
        );
      canvas.drawPath(ink, stroke..strokeWidth = 1.8);
    }
  }

  @override
  bool shouldRepaint(_MiniCanvasThumbPainter o) =>
      o.bg != bg || o.cardCount != cardCount || o.seed != seed;
}
