import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import '../../core/api.dart';
import '../../core/platform_drop_target.dart';
import '../../core/mobile_platform.dart';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as path;
import 'package:provider/provider.dart';

import '../../core/android_bridge.dart';
import '../../core/app_state.dart';
import '../../core/format.dart';
import '../../core/models.dart';
import '../../core/open_path.dart';
import '../../l10n/l10n.dart';
import '../../theme/tokens.dart';
import '../../widgets/course_visuals.dart';
import '../../widgets/horizontal_scroller.dart';
import '../../widgets/organic_shapes.dart';
import '../../widgets/pickers.dart';
import '../../widgets/states.dart';
import '../library/notebooks.dart';
import '../library/canvas_navigation.dart';

final canvasBundleType = XTypeGroup(
  label: l10n.canvasBundleType,
  extensions: const ['coursive'],
  mimeTypes: const ['application/zip'],
  uniformTypeIdentifiers: const ['app.coursive.canvas-bundle'],
);

bool _isBundle(XFile f) => path.extension(f.name).toLowerCase() == '.coursive';

/// Opens dropped .coursive packages as new notebooks, the last one in the
/// editor; other files start a canvas of their own.
Future<void> importCanvasFiles(BuildContext context, List<XFile> files) async {
  if (files.isEmpty) return;
  final bundles = files.where(_isBundle).toList();
  files = files.where((f) => !_isBundle(f)).toList();
  Map? last;
  for (final file in bundles) {
    last = await context.read<AppState>().api.importCanvasBundle(
      file.openRead(),
      await file.length(),
    ) as Map;
    if (!context.mounted) return;
  }
  if (last != null && files.isEmpty) {
    await openCanvasSummary(context, last);
    return;
  }
  if (files.isEmpty) return;
  final title = path.basenameWithoutExtension(files.first.name);
  await startCanvas(
    context,
    title: title.characters.take(100).toString(),
    files: files,
  );
}

class CanvasGrid extends StatefulWidget {
  const CanvasGrid({super.key, this.dense = false});

  /// One row of compact cards, for a strip too low for paper-like ones.
  final bool dense;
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
        'canvas_opened',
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
      if (mounted) showToast(context, errorText(e), kind: ToastKind.error);
    } finally {
      if (mounted) {
        setState(() => working = false);
        refresh();
      }
    }
  }

  Future<void> _pickBundle() async {
    final XFile? file;
    try {
      file = await openFile(acceptedTypeGroups: [canvasBundleType]);
    } catch (e) {
      if (mounted) showToast(context, errorText(e), kind: ToastKind.error);
      return;
    }
    if (file != null) await _importFiles([file]);
  }

  Future<void> _export(Map item, bool media) async {
    final api = context.read<AppState>().api;
    final title = '${item['title'] ?? l10n.canvasUntitled}'.replaceAll(
      RegExp(r'[\\/:*?"<>|]'),
      '_',
    );
    final name = '$title.coursive';
    final android = !kIsWeb && Platform.isAndroid;
    final staging = MobilePlatform.embedded
        ? await Directory.systemTemp.createTemp('coursive-bundle-')
        : null;
    final target = staging != null
        ? path.join(staging.path, name)
        : android
        ? '${(await AndroidBridge.info())['cacheDir']}/$name'
        : await pickSavePath(
            context,
            suggestedName: name,
            type: canvasBundleType,
            confirm: l10n.commonExport,
          );
    if (target == null || !mounted) {
      if (staging != null) await staging.delete(recursive: true);
      return;
    }
    setState(() => working = true);
    try {
      await api.download('${api.canvasPath(item['id'] as String)}/bundle', {
        if (media) 'media': '1',
      }, File(target));
      if (!mounted) return;
      if (staging != null || android) {
        final saved = staging != null
            ? await MobilePlatform.share(target)
            : await AndroidBridge.saveAs(
                target,
                name: name,
                mime: 'application/zip',
              );
        await File(target).delete().catchError((_) => File(target));
        if (mounted) {
          showToast(
            context,
            saved ? l10n.canvasBundleSaved : l10n.canvasBundleNotSaved,
            kind: saved ? ToastKind.success : ToastKind.info,
          );
        }
        return;
      }
      showToast(
        context,
        l10n.canvasBundleSaved,
        action: l10n.commonShowInFolder,
        onAction: () => revealPath(target),
        kind: ToastKind.success,
      );
    } catch (e) {
      if (mounted) showToast(context, errorText(e), kind: ToastKind.error);
    } finally {
      if (staging != null) await staging.delete(recursive: true);
      if (mounted) setState(() => working = false);
    }
  }

  Future<void> _togglePin(Map item) async {
    final id = item['id'] as String;
    final pinned = item['pinned'] == true;
    try {
      await context.read<AppState>().api.patchCanvas(id, {'pinned': !pinned});
      refresh();
    } catch (e) {
      if (mounted) showToast(context, errorText(e), kind: ToastKind.error);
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
      if (mounted) showToast(context, errorText(e), kind: ToastKind.error);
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
      if (mounted) showToast(context, errorText(e), kind: ToastKind.error);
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
    return PlatformDropTarget(
      onDragEntered: (_) => setState(() => hovering = true),
      onDragExited: (_) => setState(() => hovering = false),
      onDragDone: (detail) {
        setState(() => hovering = false);
        if (detail.files.isNotEmpty) _importFiles(detail.files);
      },
      child: LayoutBuilder(
        builder: (context, box) {
          // Cards keep a paper-like ratio within whatever height they get.
          final dense = widget.dense;
          final h = box.maxHeight.isFinite
              ? box.maxHeight
              : (dense ? 64.0 : 196.0);
          final w = dense ? 228.0 : (h * 1.08).clamp(176.0, 232.0);
          final first = dense ? 176.0 : w;
          return FutureBuilder<List>(
            future: canvases,
            builder: (context, snap) {
              final loading =
                  snap.connectionState != ConnectionState.done && !snap.hasData;
              final items = snap.data ?? const [];
              final count =
                  1 + (loading ? 2 : items.length) + (snap.hasError ? 1 : 0);
              return SizedBox(
                height: h,
                child: HorizontalScroller(
                  builder: (controller) => ListView.separated(
                    controller: controller,
                    scrollDirection: Axis.horizontal,
                    padding: EdgeInsets.only(
                      right: Space.lg,
                      top: dense ? 0 : 2,
                      bottom: dense ? 0 : 2,
                    ),
                    itemCount: count,
                    separatorBuilder: (_, _) => const SizedBox(width: Space.md),
                    itemBuilder: (context, i) {
                      if (i == 0) {
                        return SizedBox(
                          width: first,
                          child: _NewCanvasCard(
                            dense: dense,
                            dropping: hovering,
                            working: working,
                            empty: !loading && items.isEmpty,
                            onTap: () async {
                              await startCanvas(context);
                              refresh();
                            },
                            onImport: _pickBundle,
                          ),
                        );
                      }
                      if (loading) {
                        return SizedBox(width: w, child: const _CardSkeleton());
                      }
                      if (i > items.length) {
                        return Center(
                          child: TextButton.icon(
                            onPressed: refresh,
                            icon: const Icon(Icons.refresh_rounded, size: 16),
                            label: Text(l10n.commonRetry),
                          ),
                        );
                      }
                      final item = items[i - 1] as Map;
                      return SizedBox(
                        width: w,
                        child: _CanvasPreviewCard(
                          key: ValueKey(item['id']),
                          dense: dense,
                          item: item,
                          app: app,
                          onTap: () async {
                            await openCanvasSummary(context, item);
                            refresh();
                          },
                          onPin: () => _togglePin(item),
                          onRename: () => _rename(item),
                          onDelete: () => _delete(item),
                          onExport: (media) => _export(item, media),
                        ),
                      );
                    },
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

/// Starts a canvas: a solid primary tile whose organic mark blooms under the
/// pointer and grows to take files dragged over the desk.
class _NewCanvasCard extends StatefulWidget {
  const _NewCanvasCard({
    this.dense = false,
    required this.dropping,
    required this.working,
    required this.empty,
    required this.onTap,
    required this.onImport,
  });
  final bool dense, dropping, working, empty;
  final VoidCallback onTap;

  /// Long press or right click offers to open a .coursive package.
  final VoidCallback onImport;

  @override
  State<_NewCanvasCard> createState() => _NewCanvasCardState();
}

class _NewCanvasCardState extends State<_NewCanvasCard> {
  bool _hover = false, _down = false;

  Future<void> _more(BuildContext context, [Offset? at]) async {
    final box = context.findRenderObject() as RenderBox;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final origin = at ?? box.localToGlobal(box.size.center(Offset.zero));
    final action = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        origin & const Size(1, 1),
        Offset.zero & overlay.size,
      ),
      items: [
        PopupMenuItem(
          value: 'import',
          child: Row(
            children: [
              const Icon(Icons.unarchive_outlined, size: 18),
              const SizedBox(width: Space.sm),
              Text(l10n.canvasImportBundle),
            ],
          ),
        ),
      ],
    );
    if (action == 'import') widget.onImport();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final drop = widget.dropping;
    final lit = _hover || drop;
    final bg = drop ? cs.primary : cs.primaryContainer;
    final fg = drop ? cs.onPrimary : cs.onPrimaryContainer;
    final dense = widget.dense;
    final markSize = dense ? 40.0 : 52.0;
    Widget mark(double t) => Transform.rotate(
      angle: t * math.pi / 4,
      child: CustomPaint(
        size: Size.square(markSize),
        painter: _BlobPainter(
          morphRadii(OrganicShape.cookie9, OrganicShape.clover4, t * 0.7),
          drop ? cs.onPrimary : cs.primary,
        ),
        child: SizedBox.square(
          dimension: markSize,
          child: Transform.rotate(
            angle: -t * math.pi / 4,
            child: widget.working
                ? Padding(
                    padding: EdgeInsets.all(markSize * 0.29),
                    child: CircularProgressIndicator(
                      strokeWidth: 2.5,
                      color: drop ? cs.primary : cs.onPrimary,
                    ),
                  )
                : Icon(
                    drop ? Icons.file_download_rounded : Icons.add_rounded,
                    size: markSize * 0.54,
                    color: drop ? cs.primary : cs.onPrimary,
                  ),
          ),
        ),
      ),
    );
    Widget label() => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          drop ? l10n.canvasDropToStart : l10n.canvasStartNew,
          style: (dense ? tt.titleSmall : tt.titleMedium)?.copyWith(
            color: fg,
            fontWeight: FontWeight.w600,
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 2),
        Text(
          widget.empty ? l10n.canvasFirstHint : l10n.canvasDropOrBlank,
          style: tt.bodySmall?.copyWith(color: fg.withValues(alpha: 0.78)),
          maxLines: dense ? 1 : 2,
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: AnimatedScale(
        scale: _down ? 0.96 : 1,
        duration: Motion.short4,
        curve: Motion.emphasized,
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: lit ? 1 : 0),
          duration: Motion.long2,
          curve: Motion.emphasized,
          builder: (context, t, _) => Material(
            color: Color.lerp(cs.primaryContainer, bg, drop ? 1 : 0),
            borderRadius: BorderRadius.circular(
              (dense ? Corners.lg : Corners.lgIncreased) + t * 8,
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: widget.working ? null : widget.onTap,
              onLongPress: widget.working ? null : () => _more(context),
              onSecondaryTapUp: widget.working
                  ? null
                  : (d) => _more(context, d.globalPosition),
              onTapDown: (_) => setState(() => _down = true),
              onTapCancel: () => setState(() => _down = false),
              onTapUp: (_) => setState(() => _down = false),
              child: Stack(
                children: [
                  // A large soft shape drifting in from the corner.
                  Positioned(
                    right: (dense ? -56 : -40) + t * 10,
                    top: (dense ? -52 : -36) + t * 8,
                    child: Transform.rotate(
                      angle: t * math.pi / 6,
                      child: CustomPaint(
                        size: const Size.square(140),
                        painter: _BlobPainter(
                          morphRadii(
                            OrganicShape.cookie9,
                            OrganicShape.softBurst,
                            t,
                          ),
                          (drop ? cs.onPrimary : cs.primary).withValues(
                            alpha: 0.12 + t * 0.06,
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (dense)
                    Positioned.fill(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: Space.md,
                        ),
                        child: Row(
                          children: [
                            mark(t),
                            const SizedBox(width: Space.md),
                            Expanded(child: label()),
                          ],
                        ),
                      ),
                    )
                  else
                    Padding(
                      padding: const EdgeInsets.all(Space.lg),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [mark(t), const Spacer(), label()],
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

class _BlobPainter extends CustomPainter {
  _BlobPainter(this.radii, this.color);
  final Float64List radii;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) => canvas.drawPath(
    shapePath(radii, Offset.zero & size),
    Paint()..color = color,
  );
  @override
  bool shouldRepaint(_BlobPainter o) =>
      o.color != color || !listEquals(o.radii, radii);
}

class _CardSkeleton extends StatelessWidget {
  const _CardSkeleton();
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(Corners.lgIncreased),
      ),
    );
  }
}

/// A colour scheme of its own for each canvas: its course's, or one grown
/// from a hue its title picks, so the desk reads at a glance.
final _schemes = <(int, Brightness), ColorScheme>{};

ColorScheme _canvasScheme(BuildContext context, String title, Course? course) {
  if (course != null) return courseScheme(context, course);
  final theme = Theme.of(context);
  final hue = (title.hashCode.abs() % 12) * 30;
  return _schemes.putIfAbsent(
    (hue, theme.brightness),
    () => ColorScheme.fromSeed(
      seedColor: HSLColor.fromAHSL(1, hue.toDouble(), 0.5, 0.45).toColor(),
      brightness: theme.brightness,
      dynamicSchemeVariant: DynamicSchemeVariant.tonalSpot,
    ),
  );
}

class _CanvasPreviewCard extends StatefulWidget {
  const _CanvasPreviewCard({
    super.key,
    this.dense = false,
    required this.item,
    required this.app,
    required this.onTap,
    required this.onPin,
    required this.onRename,
    required this.onDelete,
    required this.onExport,
  });
  final bool dense;
  final Map item;
  final AppState app;
  final VoidCallback onTap;
  final VoidCallback onPin;
  final VoidCallback onRename;
  final VoidCallback onDelete;
  final ValueChanged<bool> onExport;

  @override
  State<_CanvasPreviewCard> createState() => _CanvasPreviewCardState();
}

class _CanvasPreviewCardState extends State<_CanvasPreviewCard> {
  bool _hover = false, _down = false;

  void _handleAction(String action) {
    switch (action) {
      case 'pin':
        widget.onPin();
      case 'rename':
        widget.onRename();
      case 'delete':
        widget.onDelete();
      case 'export':
        widget.onExport(false);
      case 'export-media':
        widget.onExport(true);
    }
  }

  List<PopupMenuEntry<String>> _menu(ColorScheme cs) {
    final pinned = widget.item['pinned'] == true;
    Widget row(IconData icon, String label, [Color? color]) => Row(
      children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: Space.sm),
        Text(label, style: color == null ? null : TextStyle(color: color)),
      ],
    );
    return [
      PopupMenuItem(
        value: 'pin',
        child: row(
          pinned ? Icons.push_pin_outlined : Icons.push_pin_rounded,
          pinned ? l10n.canvasUnpin : l10n.canvasPin,
        ),
      ),
      PopupMenuItem(
        value: 'rename',
        child: row(Icons.edit_outlined, l10n.commonRename),
      ),
      PopupMenuItem(
        value: 'export',
        child: row(Icons.ios_share_rounded, l10n.canvasExportBundle),
      ),
      PopupMenuItem(
        value: 'export-media',
        child: row(Icons.movie_outlined, l10n.canvasExportBundleMedia),
      ),
      PopupMenuItem(
        value: 'delete',
        child: row(Icons.delete_outline_rounded, l10n.commonDelete, cs.error),
      ),
    ];
  }

  Future<void> _showContextMenu(BuildContext context, Offset globalPos) async {
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final action = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        globalPos & const Size(1, 1),
        Offset.zero & overlay.size,
      ),
      items: _menu(Theme.of(context).colorScheme),
    );
    if (mounted && action != null) _handleAction(action);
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
    final packs = [
      for (final id in (item['pack_ids'] as List?) ?? const [])
        widget.app.course('$id'),
    ];
    final course = packs.whereType<Course>().firstOrNull;
    final packName =
        course?.title ??
        (packs.isEmpty ? null : '${(item['pack_ids'] as List).first}');
    final lastOpened = (item['last_opened_at'] as num?)?.toInt() ?? 0;
    final updated = (item['updated_at'] as num?)?.toInt() ?? 0;
    final updatedSec = lastOpened > 0 ? lastOpened : updated;
    final updatedLabel = updatedSec > 0
        ? fmtRelative(DateTime.fromMillisecondsSinceEpoch(updatedSec * 1000))
        : '';
    final scheme = _canvasScheme(context, title, course);
    final meta = [
      packName ?? l10n.canvasCardCount(cardCount),
      if (updatedLabel.isNotEmpty) updatedLabel,
    ].join(' · ');

    // A row: the desk in a small square, then its title and what it holds.
    Widget dense(double h) => Padding(
      padding: const EdgeInsets.all(Space.sm),
      child: Row(
        children: [
          AspectRatio(
            aspectRatio: 1,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(Corners.md),
              child: CustomPaint(
                painter: _DeskThumbPainter(
                  scheme: scheme,
                  cardCount: cardCount,
                  seed: title.hashCode.abs(),
                  lecture: isLecture,
                  lift: h,
                ),
              ),
            ),
          ),
          const SizedBox(width: Space.md),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    if (pinned) ...[
                      Icon(
                        Icons.push_pin_rounded,
                        size: 14,
                        color: scheme.primary,
                      ),
                      const SizedBox(width: 3),
                    ],
                    Flexible(
                      child: Text(
                        title,
                        style: tt.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: Color.lerp(cs.onSurface, scheme.primary, h),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  drafts > 0 ? l10n.canvasDraftCount(drafts) : meta,
                  style: tt.bodySmall?.copyWith(
                    color: drafts > 0 ? scheme.tertiary : cs.onSurfaceVariant,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onLongPressStart: (d) => _showContextMenu(context, d.globalPosition),
        onSecondaryTapUp: (d) => _showContextMenu(context, d.globalPosition),
        child: AnimatedScale(
          scale: _down ? 0.97 : 1,
          duration: Motion.short4,
          curve: Motion.emphasized,
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: _hover ? 1 : 0),
            duration: Motion.medium4,
            curve: Motion.emphasized,
            builder: (context, h, _) => Transform.translate(
              offset: Offset(0, -3 * h),
              child: Material(
                color: Color.lerp(
                  cs.surfaceContainerLowest,
                  scheme.surfaceContainerLowest,
                  0.5,
                ),
                elevation: h * 4,
                shadowColor: scheme.shadow.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(
                  widget.dense ? Corners.lg : Corners.lgIncreased,
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: widget.onTap,
                  onTapDown: (_) => setState(() => _down = true),
                  onTapCancel: () => setState(() => _down = false),
                  onTapUp: (_) => setState(() => _down = false),
                  child: widget.dense
                      ? dense(h)
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(
                              child: Stack(
                                children: [
                                  Positioned.fill(
                                    child: CustomPaint(
                                      painter: _DeskThumbPainter(
                                        scheme: scheme,
                                        cardCount: cardCount,
                                        seed: title.hashCode.abs(),
                                        lecture: isLecture,
                                        lift: h,
                                      ),
                                    ),
                                  ),
                                  if (pinned)
                                    Positioned(
                                      top: Space.sm,
                                      left: Space.sm,
                                      child: _Pill(
                                        color: scheme.primary,
                                        child: Icon(
                                          Icons.push_pin_rounded,
                                          size: 13,
                                          color: scheme.onPrimary,
                                        ),
                                      ),
                                    ),
                                  if (isLecture)
                                    Positioned(
                                      left: Space.sm,
                                      bottom: Space.sm,
                                      child: _Pill(
                                        color: scheme.tertiaryContainer,
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              Icons.play_arrow_rounded,
                                              size: 14,
                                              color: scheme.onTertiaryContainer,
                                            ),
                                            const SizedBox(width: 2),
                                            Text(
                                              l10n.canvasLectureBadge,
                                              style: tt.labelSmall?.copyWith(
                                                color:
                                                    scheme.onTertiaryContainer,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  if (drafts > 0)
                                    Positioned(
                                      right: Space.sm,
                                      bottom: Space.sm,
                                      child: _Pill(
                                        color: scheme.tertiary,
                                        child: Text(
                                          l10n.canvasDraftCount(drafts),
                                          style: tt.labelSmall?.copyWith(
                                            color: scheme.onTertiary,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ),
                                  Positioned(
                                    top: Space.xs,
                                    right: Space.xs,
                                    child: AnimatedOpacity(
                                      opacity: 0.72 + 0.28 * h,
                                      duration: Motion.short4,
                                      child: Material(
                                        color: cs.surfaceContainerLowest
                                            .withValues(alpha: 0.92),
                                        shape: const CircleBorder(),
                                        clipBehavior: Clip.antiAlias,
                                        child: PopupMenuButton<String>(
                                          tooltip: l10n.commonMore,
                                          padding: EdgeInsets.zero,
                                          iconSize: 18,
                                          constraints: const BoxConstraints(
                                            minWidth: 28,
                                            minHeight: 28,
                                          ),
                                          onSelected: _handleAction,
                                          itemBuilder: (_) => _menu(cs),
                                          icon: Icon(
                                            Icons.more_horiz_rounded,
                                            color: cs.onSurfaceVariant,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(
                                Space.md,
                                Space.sm,
                                Space.md,
                                Space.md,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    title,
                                    style: tt.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w600,
                                      color: Color.lerp(
                                        cs.onSurface,
                                        scheme.primary,
                                        h,
                                      ),
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  const SizedBox(height: 3),
                                  Row(
                                    children: [
                                      Container(
                                        width: 8,
                                        height: 8,
                                        decoration: BoxDecoration(
                                          color: scheme.primary,
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                      const SizedBox(width: Space.xs + 2),
                                      Expanded(
                                        child: Text(
                                          meta,
                                          style: tt.bodySmall?.copyWith(
                                            color: cs.onSurfaceVariant,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.color, required this.child});
  final Color color;
  final Widget child;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(Corners.full),
    ),
    child: child,
  );
}

/// The canvas in miniature, in its own colours: a sheet of paper with a few
/// cards on it — as many as the canvas holds, up to four — joined by a
/// thread of ink. Hovered, the cards rise off the paper at different depths.
class _DeskThumbPainter extends CustomPainter {
  _DeskThumbPainter({
    required this.scheme,
    required this.cardCount,
    required this.seed,
    required this.lecture,
    required this.lift,
  });
  final ColorScheme scheme;
  final int cardCount, seed;
  final bool lecture;
  final double lift;

  @override
  void paint(Canvas canvas, Size size) {
    final s = scheme;
    final r = Offset.zero & size;
    canvas.drawRect(r, Paint()..color = s.surfaceContainerHigh);
    // A faint grid of dots, like the canvas itself.
    final dot = Paint()..color = s.outlineVariant.withValues(alpha: 0.55);
    for (var x = 9.0; x < size.width; x += 13) {
      for (var y = 9.0; y < size.height; y += 13) {
        canvas.drawCircle(Offset(x, y), 0.9, dot);
      }
    }
    // A soft organic wash in one corner.
    final rnd = math.Random(seed);
    final wash = size.height * 1.1;
    canvas.save();
    canvas.translate(
      rnd.nextBool() ? size.width - wash * 0.55 : -wash * 0.45,
      size.height - wash * 0.5,
    );
    canvas.drawPath(
      shapePath(
        shapeRadii(OrganicShape.cookie7),
        Offset.zero & Size.square(wash),
        rotation: rnd.nextDouble(),
      ),
      Paint()..color = s.primaryContainer.withValues(alpha: 0.7),
    );
    canvas.restore();

    final n = cardCount <= 0 ? 1 : math.min(cardCount, 4);
    final fills = [
      s.surfaceContainerLowest,
      s.secondaryContainer,
      s.tertiaryContainer,
      s.primaryContainer,
    ];
    final rects = <RRect>[];
    for (var i = 0; i < n; i++) {
      final w = size.width * (0.3 + rnd.nextDouble() * 0.16);
      final h = size.height * (0.28 + rnd.nextDouble() * 0.16);
      final x =
          size.width * 0.08 +
          (size.width * 0.84 - w) * ((i + rnd.nextDouble() * 0.6) / n);
      final y =
          size.height * 0.12 + (size.height * 0.68 - h) * rnd.nextDouble();
      final depth = 0.5 + i * 0.35;
      final rr = RRect.fromRectAndRadius(
        Rect.fromLTWH(x, y - lift * 4 * depth, w, h),
        const Radius.circular(7),
      );
      rects.add(rr);
      // Shadow grows as the card rises.
      canvas.drawRRect(
        rr.shift(Offset(0, 1.5 + lift * 3 * depth)),
        Paint()
          ..color = s.shadow.withValues(alpha: 0.10 + lift * 0.08)
          ..maskFilter = MaskFilter.blur(
            BlurStyle.normal,
            2 + lift * 3 * depth,
          ),
      );
      canvas.drawRRect(rr, Paint()..color = fills[i % fills.length]);
      // A heading bar and a line of text on each card.
      final bar = i == 0 && lecture ? s.tertiary : s.primary;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(rr.left + 7, rr.top + 7, rr.width * 0.5, 4.5),
          const Radius.circular(2.25),
        ),
        Paint()..color = bar.withValues(alpha: 0.8),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(rr.left + 7, rr.top + 16, rr.width * 0.68, 3.5),
          const Radius.circular(1.75),
        ),
        Paint()..color = s.outline.withValues(alpha: 0.35),
      );
    }
    // A hand-drawn thread through the cards.
    if (rects.length > 1) {
      final ink = Paint()
        ..color = s.primary.withValues(alpha: 0.55)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..strokeCap = StrokeCap.round;
      final path = Path()
        ..moveTo(rects.first.center.dx, rects.first.bottom - 4);
      for (final rr in rects.skip(1)) {
        final p = path.getBounds().bottomRight;
        path.cubicTo(
          p.dx + 16,
          p.dy + 18,
          rr.left - 14,
          rr.bottom + 10,
          rr.center.dx,
          rr.bottom - 4,
        );
      }
      canvas.drawPath(path, ink);
    }
  }

  @override
  bool shouldRepaint(_DeskThumbPainter o) =>
      o.scheme != scheme ||
      o.cardCount != cardCount ||
      o.seed != seed ||
      o.lift != lift ||
      o.lecture != lecture;
}
