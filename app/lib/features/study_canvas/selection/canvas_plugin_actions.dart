import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'dart:ui';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../core/api.dart';
import '../../../core/plugin_navigation.dart';
import '../../../core/plugins.dart';
import '../../../core/ui_slots.dart';
import '../../../l10n/l10n.dart';
import '../../../theme/tokens.dart';
import '../../../widgets/states.dart';
import '../../plugins/canvas_fallback.dart';
import '../../plugins/plugin_actions.dart' show PluginViewPatch;
import '../../plugins/plugin_contributions.dart';
import '../../plugins/selection_context.dart';
import '../../plugins/srs.dart';
import '../model/markdown_passage_locator.dart';
import '../model/study_document.dart';
import '../scope/canvas_config.dart';
import '../scope/canvas_ports.dart';
import 'canvas_commands.dart' show CanvasAction, CanvasActionRegistry, CanvasGroup;

void registerPluginActions(CanvasActionRegistry r, StudyCard? card, {StudyPluginObject? object}) {
  final scope = r.scope;
  final slots = scope.context.read<UiSlotRegistry?>();
  final store = scope.context.read<PluginStore?>();
  final d = r.document;
  if (slots != null) {
    final targets = [
      if (object == null) ...['canvas.toolbar.tools', 'canvas.overlay'],
      if (card != null || object != null) 'canvas.card.actions',
    ];
    for (final target in targets) {
      for (final slot in slots.contributions(target)) {
        final id = slot.pluginId;
        final overlay = target == 'canvas.overlay';
        final name = store?.byId(id)?['title'] ?? id;
        bool current() => slots.current(slot) && (store == null || store.byId(id)?['state'] == 'enabled');
        if (!current()) continue;
        final action = CanvasAction(
          slot.registrationKey,
          '$name · ${slot.id}',
          overlay ? Icons.picture_in_picture_alt : Icons.extension_outlined,
          () async {
            if (overlay) {
              scope.update(() => scope.bars.openOverlay = slot.registrationKey);
              return;
            }
            await _open(r, slots, slot, card, object);
          },
          extension: true,
          current: current,
          group: CanvasGroup.extra,
        );
        r.register(action);
      }
    }
    for (final id in slots.failures) {
      r.register(
        CanvasAction(
          '$id/retry',
          '$id · ${l10n.canvasPluginError}',
          Icons.warning_amber,
          () => showDialog<void>(
            context: scope.context,
            builder: (ctx) => AlertDialog(content: _failure(ctx, id, slots)),
          ),
          current: () => slots.failures.contains(id),
          extension: true,
        ),
      );
    }
  }
  for (final o in object == null ? d.pluginObjects : [object]) {
    void entry(String verb, String label, IconData icon, FutureOr<void> Function() run) {
      r.register(
        CanvasAction(
          'canvas/$verb-${Uri.encodeComponent(o.id)}',
          object == null ? '$label · ${o.title}' : label,
          icon,
          run,
          menu: object != null,
          group: CanvasGroup.extra,
        ),
      );
    }

    entry(
      'locate',
      l10n.studyCenterCard,
      Icons.center_focus_strong,
      () => scope.viewport.flyTo(scope.viewport.size.center(Offset.zero) - o.rect.center * d.zoom, d.zoom),
    );
    entry('download', l10n.studyPluginObjectExport, Icons.download, () => scope.scene.exportPluginObject(o));
    if (o.mode == 'edit') {
      entry('rename', l10n.commonRename, Icons.edit_outlined, () async {
        final title = await scope.scene.askCardTitle(o.title);
        if (title != null && r.selection.matches(scope, d) && d.pluginById(o.id) == o) {
          d.renamePluginObject(o, title);
        }
      });
    }
    entry('remove', object == null ? l10n.studyPluginObjectRemove : l10n.studyCardDelete, Icons.delete_outline, () {
      d.removePluginObject(o.id);
    });
  }
}

List<PopupMenuEntry<String>> pluginObjectMenu(CanvasScope scope, StudyPluginObject o) {
  final r = CanvasActionRegistry(scope);
  registerPluginActions(r, null, object: o);
  return [
    for (final a in CanvasActionRegistry.menu(r.actions).values.expand((g) => g))
      PopupMenuItem<String>(onTap: () => unawaited(r.execute(a.id)), child: Text(a.label)),
  ];
}

Widget _failure(BuildContext context, String id, UiSlotRegistry slots) {
  final store = context.read<PluginStore?>();
  return Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(l10n.canvasPluginError),
      Wrap(
        children: [
          TextButton(
            onPressed: () async {
              slots.retry(id);
              if (store != null) {
                try {
                  await store.load();
                } catch (_) {
                  slots.fail(id);
                }
              }
              if (context.mounted) Navigator.pop(context);
            },
            child: Text(l10n.commonRetry),
          ),
          TextButton(
            onPressed: () async {
              try {
                if (store != null) await store.update(id, {'enabled': false});
                slots.removePlugin(id);
                if (context.mounted) Navigator.pop(context);
              } catch (_) {
                slots.fail(id);
              }
            },
            child: Text(l10n.commonDisable),
          ),
        ],
      ),
    ],
  );
}

Future<void> _open(
  CanvasActionRegistry r,
  UiSlotRegistry slots,
  UiSlotContribution slot,
  StudyCard? card,
  StudyPluginObject? object,
) async {
  final scope = r.scope, scene = scope.scene, d = r.document, id = slot.pluginId;
  final revision = d.revision, edit = d.edit;
  bool current() =>
      scope.mounted && scope.document == d && d.edit == edit && d.revision == revision && slots.current(slot);
  final bounds = card?.rect ?? object?.rect;
  final data = slot.target == 'canvas.card.actions'
      ? <String, dynamic>{
          'card_id': card?.id ?? object!.id,
          'scope': scene.studyScope,
          'type': card?.type ?? object!.type,
          'title': card != null ? scene.cardHeader(card) : object!.title,
          'text': (card?.contentText ?? object!.text).characters.take(2000).toString(),
          'edit': edit,
          'srs': (card?.srs ?? object?.srs)?.json(),
          'sources': card == null ? object!.anchors : [for (final a in card.sources.take(32)) a.json()],
          'canvas_revision': d.pluginRevision,
        }
      : scene.pluginContext(id);
  await showDialog<void>(
    context: scope.context,
    builder: (ctx) => AlertDialog(
      title: Text(slot.id),
      content: SingleChildScrollView(
        child: ListenableBuilder(
          listenable: slots,
          builder: (ctx, _) {
            if (slots.failures.contains(id)) return _failure(ctx, id, slots);
            if (!slots.current(slot)) return Text(l10n.commonDisabled);
            return PluginViewPatchScope(
              current: current,
              onFailure: () {
                if (slots.current(slot)) slots.fail(id);
              },
              inkPreview: bounds == null ? null : () => scene.inkPreview(bounds),
              onPatch: (owner, patch) async {
                if (!ctx.mounted || owner != id || !current()) return;
                await d.runAction(() => scene.pluginPatch(owner, patch, current: current));
                if (ctx.mounted && d.edit != edit && ModalRoute.isCurrentOf(ctx) == true) {
                  Navigator.pop(ctx);
                }
              },
              child: Builder(
                builder: (ctx) {
                  try {
                    return slot.builder(ctx, Map.unmodifiable(data));
                  } catch (_) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (ctx.mounted && slots.current(slot)) slots.fail(id);
                    });
                    return _failure(ctx, id, slots);
                  }
                },
              ),
            );
          },
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l10n.commonClose))],
    ),
  );
}

const _canvasSlotWidth = 240.0;
const _pluginActionExtent = 40.0;

mixin StudyPlugins on SceneBase {
  @override
  /// The enabled plugin ids, or none outside the app shell.
  Set<String> activePlugins() {
    try {
      return {for (final p in context.watch<PluginStore>().active) '${p['id']}'};
    } catch (_) {
      return const {};
    }
  }

  @override
  Widget overlayPanel(StudyDocument d, String key) {
    final active = context.watch<UiSlotRegistry?>()?.contributions('canvas.overlay');
    final overlay = active?.where((c) => c.registrationKey == key).firstOrNull;
    if (overlay == null) return const SizedBox.shrink();
    final top = canvasScope.bars.topBarsBottom + Space.md;
    return Positioned(
      top: top,
      right: Space.md,
      width: math.min(_canvasSlotWidth, math.max(0, canvasScope.viewport.size.width - 2 * Space.md)),
      child: Material(
        elevation: 4,
        borderRadius: Corners.all(Corners.md),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: math.max(0, canvasScope.viewport.size.height - top - Space.md)),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Align(
                  alignment: Alignment.centerRight,
                  child: IconButton(
                    key: const ValueKey('study-overlay-close'),
                    tooltip: l10n.commonClose,
                    icon: const Icon(Icons.close),
                    onPressed: () => update(() => canvasScope.bars.openOverlay = null),
                  ),
                ),
                IgnorePointer(child: CanvasSlot(overlay, {'canvas_revision': d.pluginRevision})),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _pluginTitle(String id) {
    try {
      return '${context.read<PluginStore>().byId(id)?['title'] ?? id}';
    } catch (_) {
      return id;
    }
  }

  // Repaint only the visible strokes within the selected card. No source
  // image, plugin content, adjacent card or desktop enters the preview.
  @override
  Future<Uint8List?> inkPreview(Rect rect) async {
    final d = document;
    if (d == null || rect.isEmpty) return null;
    final strokes = d.inkIn(rect).where(d.strokeVisible).toList();
    if (strokes.isEmpty) return null;
    final scale = math.min(2.0, 800 / rect.longestSide);
    final recorder = ui.PictureRecorder();
    final c = Canvas(recorder)
      ..drawColor(Colors.white, BlendMode.src)
      ..scale(scale)
      ..translate(-rect.left, -rect.top)
      ..clipRect(rect);
    for (final stroke in strokes) {
      final path = Path()..moveTo(stroke.points.first.p.dx, stroke.points.first.p.dy);
      for (final pt in stroke.points.skip(1)) {
        path.lineTo(pt.p.dx, pt.p.dy);
      }
      final pen = Paint()
        ..color = Colors.black
        ..strokeWidth = stroke.width
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;
      if (stroke.points.length == 1) {
        c.drawCircle(stroke.points.first.p, stroke.width / 2, pen);
      } else {
        c.drawPath(path, pen);
      }
    }
    final picture = recorder.endRecording();
    try {
      final img = await picture.toImage((rect.width * scale).ceil(), (rect.height * scale).ceil());
      try {
        return (await img.toByteData(format: ui.ImageByteFormat.png))?.buffer.asUint8List();
      } finally {
        img.dispose();
      }
    } finally {
      picture.dispose();
    }
  }

  // Matches the daemon's workspace digest on card-ink events.
  @override
  String get studyScope {
    final ref = widget.canvasId;
    return sha256.convert(utf8.encode(ref)).toString();
  }

  @override
  Widget pluginObject(StudyPluginObject o, Rect stage, bool active) => Positioned(
    key: ValueKey('study-plugin/${o.id}'),
    left: o.rect.left - stage.left,
    top: o.rect.top - stage.top,
    width: o.rect.width,
    height: o.rect.height,
    child: ValueListenableBuilder<bool>(
      valueListenable: canvasScope.input.pinching,
      builder: (context, pinching, child) {
        final enabled =
            !pinching &&
            canvasScope.tools.activeTool == StudyTool.select &&
            !canvasScope.transfer.snapshotting &&
            o.mode != 'fixed';
        return IgnorePointer(
          ignoring: !enabled,
          child: _PluginGesture(
            object: o,
            enabled: enabled,
            document: document!,
            open: () => _openPluginReader(o.id),
            onRejected: (message) => toast(l10n.studyPluginBatchFailed(message), kind: ToastKind.error),
            child: child!,
          ),
        );
      },
      child: RepaintBoundary(
        child: RotatedBox(
          quarterTurns: o.quarterTurns,
          child: Stack(
            fit: StackFit.expand,
            children: [
              ClipRect(child: _pluginBody(o, active)),
              if (o.mode != 'fixed') ...[
                Positioned(
                  top: 0,
                  right: _pluginActionExtent,
                  child: IconButton(
                    tooltip: l10n.studyOpenMaterial,
                    icon: const Icon(Icons.open_in_full_rounded, size: 16),
                    onPressed: () => _openPluginReader(o.id),
                  ),
                ),
                Positioned(
                  top: 0,
                  right: 0,
                  child: PopupMenuButton<String>(
                    tooltip: l10n.commonMore,
                    icon: const Icon(Icons.more_horiz, size: 16),
                    itemBuilder: (_) => pluginObjectMenu(canvasScope, o),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    ),
  );

  Widget _pluginBody(StudyPluginObject object, bool active) {
    final fallback = SingleChildScrollView(child: CanvasFallback(model: object.fallback));
    if (!active) return fallback;
    final key = '${object.pluginId}/${object.rendererId}';
    final registry = context.read<UiSlotRegistry?>();
    final matches =
        registry
            ?.contributions('canvas.card.renderer')
            .where((c) => c.slotKey == key && c.pluginId == object.pluginId)
            .toList() ??
        [];
    if (matches.isEmpty && !(object.json()['content']['data'] as Map? ?? {}).containsKey('renderer')) {
      return _StudyPluginCard(object: object, plugin: _pluginTitle(object.pluginId));
    }
    if (matches.length != 1) return fallback;
    final d = document!, edit = d.edit, rev = d.revision;
    bool current() =>
        mounted &&
        document == d &&
        edit == d.edit &&
        rev == d.revision &&
        registry!.current(matches.single) &&
        d.pluginById(object.id) == object;
    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: PluginRenderFallback(
        fallback: fallback,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(Space.md, _pluginActionExtent, Space.md, Space.md),
          child: PluginViewPatchScope(
            current: current,
            onFailure: () {
              if (current()) registry!.fail(object.pluginId);
            },
            inkPreview: () => inkPreview(object.rect),
            onPatch: (id, patch) async {
              if (id != object.pluginId || document?.pluginById(object.id) != object) {
                return;
              }
              if (patch.patch['canvas'] != null && object.mode != 'edit') {
                return;
              }
              if (current()) await d.runAction(() => pluginPatch(id, patch, current: current));
            },
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CanvasSlot(matches.single, {
                  'object': object.json(),
                  'canvas_revision': document!.pluginRevision,
                }, fallback: fallback),
                for (final anchor in object.anchors)
                  if (anchor['kind'] == 'selection')
                    TextButton.icon(
                      icon: const Icon(Icons.link, size: 16),
                      onPressed: () => _jumpToSelection(anchor['selection'] as Map<dynamic, dynamic>),
                      label: Text(
                        selectionLabel({
                          ...anchor['selection'] as Map,
                          if (anchor['text'] != null) 'sentence': anchor['text'],
                        }),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _openPluginReader(String id) {
    final d = document!;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (route) => PluginViewPatchScope(
          onPatch: pluginPatch,
          child: ListenableBuilder(
            listenable: d,
            builder: (route, _) {
              final object = d.pluginById(id);
              final active = route.watch<PluginStore?>()?.active.any((p) => p['id'] == object?.pluginId) ?? false;
              if (object != null && active) {
                final page = route.watch<PluginNavigationRegistry?>()?.byRoute(
                  'plugin:${object.pluginId}:${object.rendererId}',
                );
                if (page != null &&
                    page.pluginId == object.pluginId &&
                    page.renderer == 'web-ui' &&
                    route.read<PluginPageBuilderRegistry?>() != null) {
                  return PluginPageOutlet(page: page);
                }
              }
              return Scaffold(
                appBar: AppBar(title: Text(object?.title ?? l10n.studyEvidenceMissing)),
                body: object == null ? Center(child: Text(l10n.studyEvidenceMissing)) : _pluginBody(object, active),
              );
            },
          ),
        ),
      ),
    );
  }

  /// What a canvas tool may read as `context.*`: this lecture, the revision a
  /// batch is checked against, the centre of the view in canvas units and the
  /// plugin's own objects. Nothing of another plugin is passed.
  @override
  Map<String, dynamic> pluginContext(String pluginId) {
    final d = document!, centre = canvasScope.viewport.toWorld(canvasScope.viewport.size.center(Offset.zero));
    return {
      'lecture_id': widget.player?.lectureId ?? '',
      'scope': studyScope,
      'canvas_revision': d.pluginRevision,
      'canvas_x': centre.dx,
      'canvas_y': centre.dy,
      'canvas_objects': [
        for (final o in d.pluginObjects)
          if (o.pluginId == pluginId) {'id': o.id, 'revision': o.revision},
      ],
    };
  }

  @override
  /// Commits a tool's `canvas` batch: checked whole against the current plugin
  /// objects, shown for approval when it overwrites or deletes, and refused
  /// whole when the canvas changed in between.
  Future<void> pluginPatch(String pluginId, PluginViewPatch patch, {bool Function()? current}) async {
    final d = document, raw = patch.patch['canvas'];
    final edit = d?.edit, revision = d?.revision;
    if (current?.call() == false) return;
    if (!mounted || d == null || !enabledPlugins.contains(pluginId)) return;
    try {
      if (patch.patch['jump'] case final Map jump) {
        if (jump['scope'] != studyScope) {
          toast(l10n.studyEvidenceMissing, kind: ToastKind.warning);
          return;
        }
        if (jump['selection'] case final Map selected) {
          await _jumpToSelection(selected);
        } else if (jump['object_id'] is String) {
          await canvasScope.evidence.focusSource(StudyAnchor.fromJson(jump));
        } else if (jump['card_id'] is String) {
          final id = jump['card_id'] as String;
          final card = d.cardById(id);
          if (card != null) {
            canvasScope.evidence.showCanvasReference(card);
          } else if (d.pluginById(id) case final obj?) {
            canvasScope.viewport.flyTo(
              canvasScope.viewport.size.center(Offset.zero) - obj.rect.center * d.zoom,
              d.zoom,
            );
          }
        }
        return;
      }
      if (patch.patch['study'] case final Map study) {
        if (study['card_id'] is! String || study['edit'] is! int || !study.containsKey('srs')) {
          throw FormatException(l10n.studySelectionChanged);
        }
        d.setCardSrs(study['card_id'] as String, study['srs'], study['edit'] as int);
        return;
      }
      final StudyPluginBatch? batch;
      if (patch.patch['merge'] case final Map merge) {
        batch = await _mergePassage(d, pluginId, merge);
      } else if (raw != null) {
        batch = d.checkPluginBatch(pluginId, raw);
      } else {
        return;
      }
      if (batch == null || !mounted || document != d) return;
      if (batch.needsApproval && !await _approvePluginBatch(batch)) return;
      if (!mounted ||
          d != document ||
          !enabledPlugins.contains(pluginId) ||
          d.edit != edit ||
          d.revision != revision ||
          current?.call() == false) {
        return;
      }
      d.commitPluginBatch(batch);
    } on FormatException catch (e) {
      if (mounted) toast(l10n.studyPluginBatchFailed(e.message), kind: ToastKind.error);
    } catch (_) {
      if (mounted) toast(l10n.studySelectionChanged, kind: ToastKind.warning);
    }
  }

  Future<StudyPluginBatch?> _mergePassage(StudyDocument d, String owner, Map request) async {
    final raw = request['selection'];
    final sel = raw is Map ? SelectionContext.parse(raw.cast<String, dynamic>()) : null;
    final card = sel == null ? null : d.cardById(sel.cardId);
    if (sel == null || card == null || !d.visible(card.layer)) {
      throw FormatException(l10n.studySelectionChanged);
    }
    final data = sel.toJson();
    String? sentence = data['sentence'] as String?;
    if (sel.kind == 'subtitle') {
      if (canvasScope.transfer.selectedCue(card, data) == null) {
        throw FormatException(l10n.studySelectionChanged);
      }
    } else {
      final edit = d.edit;
      final text = sel.kind == 'pdf' && card.type == 'pdfdoc'
          ? (await canvasScope.edits.loadPDFPage(card, data['page'] as int))['text'] as String? ?? ''
          : card.contentText;
      final range = data['utf16_range'] as List;
      final start = range.first as int, end = range.last as int;
      if (!mounted || document != d || d.edit != edit || end > text.length || text.substring(start, end) != sel.quote) {
        throw FormatException(l10n.studySelectionChanged);
      }
      int left = start, right = end;
      final stops = RegExp(r'[。！？.!?\n]');
      while (left > 0 && left > start - 240 && !stops.hasMatch(text[left - 1])) {
        left--;
      }
      while (right < text.length && right < end + 240 && !stops.hasMatch(text[right])) {
        right++;
      }
      if (right < text.length && stops.hasMatch(text[right])) right++;
      if (right - left <= 8192) sentence = text.substring(left, right).trim();
    }
    return d.mergeSelection(
      owner,
      request,
      canvasScope.drawer.placeNear(card.visualBounds, const Size(340, 340)).topLeft,
      sentence: sentence,
    );
  }

  Future<void> _jumpToSelection(Map raw) async {
    final selection = SelectionContext.parse(raw.cast<String, dynamic>());
    if (selection == null) return;
    final card = document?.cardById(selection.cardId);
    if (card == null) {
      toast(l10n.studyEvidenceMissing, kind: ToastKind.warning);
      return;
    }
    if (selection.kind == 'subtitle') {
      final cue = canvasScope.transfer.selectedCue(card, raw);
      if (cue == null) {
        toast(l10n.studySelectionChanged, kind: ToastKind.warning);
      } else {
        await canvasScope.transfer.replaySubtitle(card, cue);
      }
      return;
    }
    final range = raw['utf16_range'] as List;
    await canvasScope.evidence.focusSource(
      StudyAnchor(
        id: studyId(),
        objectId: card.id,
        kind: selection.kind == 'pdf' ? 'pdf' : card.type,
        fingerprint: selection.kind == 'markdown' ? PassageRevision(card.text).hash : '',
        page: (raw['page'] ?? 0) as int,
        start: range.first as int,
        end: range.last as int,
        quote: selection.quote,
      ),
    );
  }

  Future<bool> _approvePluginBatch(StudyPluginBatch batch) async {
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.studyPluginBatchTitle(_pluginTitle(batch.pluginId))),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (batch.label.isNotEmpty) Text(batch.label),
              for (final o in batch.created) Text(l10n.studyPluginBatchCreate(o.title)),
              for (final o in batch.updated) Text(l10n.studyPluginBatchUpdate(o.title)),
              for (final o in batch.deleted) Text(l10n.studyPluginBatchDelete(o.title)),
              for (final edge in batch.edges) Text('+ ${edge.from} → ${edge.to}  ${edge.label}'),
              for (final edge in batch.removedEdges) Text('− ${edge.from} → ${edge.to}  ${edge.label}'),
              const SizedBox(height: Space.sm),
              Text(l10n.studyPluginBatchUndo),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(l10n.pluginProposalReject)),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(l10n.studyPluginBatchApply)),
        ],
      ),
    );
    return approved == true;
  }

  @override
  Future<void> exportPluginObject(StudyPluginObject o) async {
    try {
      final saved = await canvasScope.transfer.saveCanvasText(
        const JsonEncoder.withIndent('  ').convert(o.json()),
        name: '${o.title}.json',
        mime: 'application/json',
      );
      if (saved && mounted) toast(l10n.studyPluginObjectExported(o.title), kind: ToastKind.success);
    } catch (e) {
      if (mounted) {
        toast(l10n.studyExportError(errorText(e, fallback: l10n.studyCheckDestination)), kind: ToastKind.error);
      }
    }
  }
}

/// A plugin object whose plugin is enabled: its title, text, source and owner,
/// drawn by the host from the stored content.
class _StudyPluginCard extends StatelessWidget {
  const _StudyPluginCard({required this.object, required this.plugin});

  final StudyPluginObject object;
  final String plugin;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, tt = Theme.of(context).textTheme;
    final muted = tt.labelSmall?.copyWith(color: cs.onSurfaceVariant);
    return Container(
      padding: const EdgeInsets.all(Space.md),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: Corners.all(Corners.lg),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.extension_outlined, size: 16, color: cs.primary),
              const SizedBox(width: Space.xs),
              Expanded(
                child: Text(plugin, style: muted, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
            ],
          ),
          const SizedBox(height: Space.xs),
          Text(object.title, style: tt.titleSmall, maxLines: 2, overflow: TextOverflow.ellipsis),
          if (object.text.isNotEmpty) ...[
            const SizedBox(height: Space.xs),
            Expanded(
              child: Text(object.text, style: tt.bodySmall, overflow: TextOverflow.fade),
            ),
          ] else
            const Spacer(),
          if (object.source.isNotEmpty) Text(object.source, style: muted, maxLines: 1, overflow: TextOverflow.ellipsis),
        ],
      ),
    );
  }
}

class CanvasSlot extends StatelessWidget {
  const CanvasSlot(this.slot, this.data, {super.key, this.fallback = const SizedBox.shrink()});
  final UiSlotContribution slot;
  final Map<String, dynamic> data;
  final Widget fallback;
  @override
  Widget build(BuildContext context) {
    final registered = context.watch<UiSlotRegistry?>()?.contributions(slot.target);
    if (registered == null || !registered.contains(slot)) return fallback;
    try {
      return KeyedSubtree(key: ValueKey(slot.registrationKey), child: slot.builder(context, Map.unmodifiable(data)));
    } catch (_) {
      context.read<UiSlotRegistry?>()?.builderFailed(slot);
      return fallback;
    }
  }
}

class _PluginGesture extends StatefulWidget {
  const _PluginGesture({
    required this.object,
    required this.document,
    required this.enabled,
    required this.open,
    required this.onRejected,
    required this.child,
  });
  final StudyPluginObject object;
  final StudyDocument document;
  final bool enabled;
  final VoidCallback open;
  final ValueChanged<String> onRejected;
  final Widget child;
  @override
  State<_PluginGesture> createState() => _PluginGestureState();
}

class _PluginGestureState extends State<_PluginGesture> {
  Offset delta = Offset.zero;
  bool moving = false;
  @override
  void didUpdateWidget(_PluginGesture oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled || widget.object != oldWidget.object || widget.document != oldWidget.document) {
      moving = false;
      delta = Offset.zero;
    }
  }

  void reset() => setState(() {
    moving = false;
    delta = Offset.zero;
  });
  @override
  Widget build(BuildContext context) {
    final canMove = widget.enabled && widget.object.movable;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      supportedDevices: const {PointerDeviceKind.touch, PointerDeviceKind.mouse, PointerDeviceKind.trackpad},
      onTap: widget.enabled ? widget.open : null,
      onPanStart: canMove ? (_) => moving = true : null,
      onPanUpdate: canMove
          ? (e) {
              if (moving) setState(() => delta += e.delta);
            }
          : null,
      onPanCancel: reset,
      onPanEnd: canMove
          ? (_) {
              if (!moving) return;
              try {
                widget.document.movePluginObject(widget.object, delta);
              } on FormatException catch (e) {
                if (mounted) widget.onRejected(e.message);
              } finally {
                if (mounted) reset();
              }
            }
          : null,
      child: Transform.translate(offset: delta, child: widget.child),
    );
  }
}

String normalizedStudyKey(String value) => value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

bool samePassage(Map a, Map b) {
  if (a['kind'] != b['kind'] || a['card_id'] != b['card_id'] || a['quote'] != b['quote']) {
    return false;
  }
  if (a['kind'] == 'subtitle') {
    return a['media_ref'] == b['media_ref'] && a['start_ms'] == b['start_ms'] && a['end_ms'] == b['end_ms'];
  }
  return a['page'] == b['page'] && listEquals(a['utf16_range'] as List, b['utf16_range'] as List);
}

extension StudyLearning on StudyDocument {
  /// The host supplies identity, position, revision and owner. A repeat of
  /// the same range is a no-op even when its layout boxes changed.
  StudyPluginBatch? mergeSelection(String owner, Map request, Offset position, {String? sentence}) {
    final key = request['key'], raw = request['selection'], content = request['content'];
    if (key is! String || key.trim().isEmpty || key.length > 240 || raw is! Map || content is! Map) {
      throw const FormatException('选区卡片无效');
    }
    final selection = SelectionContext.parse(raw.cast<String, dynamic>());
    if (selection == null) throw const FormatException('选区无效');
    final normalized = normalizedStudyKey(key);
    final old = pluginObjects
        .where((o) => o.pluginId == owner && normalizedStudyKey(o.mergeKey) == normalized)
        .firstOrNull;
    final data = content['data'];
    if (data != null && data is! Map) throw const FormatException('卡片数据无效');
    final value =
        old?.json() ??
        <String, dynamic>{
          'id': studyId(),
          'schemaVersion': 1,
          'type': '$owner.card',
          'geometry': {'x': position.dx, 'y': position.dy, 'w': 340, 'h': 340},
          'createdBy': {'pluginId': owner},
          'interactionPolicy': {'mode': 'edit'},
          'content': {
            ...content,
            'data': {...?data as Map?, 'merge_key': normalized},
          },
          if (request['srs'] != null) 'srs': request['srs'],
        };
    final anchors = value['sourceAnchors'] as List? ?? [];
    if (anchors.any((a) => a['kind'] == 'selection' && samePassage(a['selection'] as Map<dynamic, dynamic>, raw))) {
      return null;
    }
    value['sourceAnchors'] = [
      ...anchors,
      {'kind': 'selection', 'selection': selection.toJson(), 'text': ?sentence},
    ];
    value['revision'] = (old?.revision ?? 0) + 1;
    return checkPluginBatch(owner, {
      'revision': pluginRevision,
      'objects': [value],
    });
  }

  void setCardSrs(String id, Object? value, int expectedEdit) {
    final card = cardById(id);
    final next = StudySrs.read(value);
    if (edit != expectedEdit || card == null || !editable(card.layer) || (value != null && next == null)) {
      throw const FormatException('卡片已变化或复习状态无效');
    }
    checkpoint();
    card.srs = next;
    changed();
  }
}
