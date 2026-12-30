import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/api.dart' show errorText;
import '../../../core/clipboard_files.dart';
import '../../../core/reference_navigation.dart';
import '../../../core/study_reference.dart';
import '../../../core/ui_slots.dart';
import '../../../l10n/l10n.dart';
import '../../../theme/tokens.dart';
import '../camera/canvas_camera_motion.dart' show centeredCardView;
import '../model/study_document.dart';
import '../readers/canvas_search_panel.dart';
import '../scope/canvas_config.dart';
import '../scope/canvas_ports.dart';

typedef _Command = ({String id, String name, String shortcut, String? reason, IconData icon, VoidCallback run});

Future<void> openCanvasCommands(
  CanvasScope scope,
  CanvasActionRegistry Function(CanvasScope) registryFor, {
  bool cardsOnly = false,
  bool extensionsOnly = false,
}) async {
  final d = scope.document;
  if (d == null ||
      scope.input.contacts.active ||
      scope.edits.textCard != null ||
      ModalRoute.isCurrentOf(scope.context) != true) {
    return;
  }
  final search = CanvasCardSearch(d, scope.scene.cardHeader);
  final context = scope.context;
  final view = View.of(context);
  final chromeHeight = view.physicalSize.height / view.devicePixelRatio - scope.viewport.size.height;
  final choice = await showDialog<VoidCallback>(
    context: context,
    builder: (ctx) {
      ctx.watch<UiSlotRegistry?>();
      final registry = registryFor(scope);
      return _Palette(
        [
          if (!cardsOnly)
            for (final a in registry.actions)
              if (!extensionsOnly ||
                  a.extension ||
                  a.id.startsWith('canvas/locate-') ||
                  a.id.startsWith('canvas/download-') ||
                  a.id.startsWith('canvas/remove-'))
                (
                  id: a.id,
                  name: a.label,
                  shortcut: a.shortcut,
                  reason: a.disabled,
                  icon: a.icon,
                  run: () {
                    unawaited(registry.execute(a.id));
                  },
                ),
        ],
        cardsOnly,
        extensionsOnly,
        (query) async {
          final rows = await scope.widget.api.listCanvases(query: query, limit: 24) as List;
          return [
            for (final row in rows.whereType<Map>())
              if (row['id'] is String && row['id'] != scope.widget.canvasId)
                (
                  id: 'canvas/jump-${row['id']}',
                  name: '${l10n.canvasJump} · ${row['title']}',
                  shortcut: '',
                  reason: null,
                  icon: Icons.dashboard_outlined,
                  run: () {
                    if (scope.mounted) {
                      openRef(
                        scope.context,
                        LibraryRef(Uri(scheme: 'coursive', host: 'canvas', pathSegments: [row['id'] as String])),
                      );
                    }
                  },
                ),
          ];
        },
        (query) => scope.mounted && identical(scope.document, d) ? search.find(query) : const [],
        (id) {
          final card = d.cardById(id);
          if (card != null && card.onCanvas && d.visible(card.layer)) {
            scope.viewport.visibility.revealSearchHit(d, card);
            // A dialog can pop before the software keyboard retracts. Restore
            // only height actually lost to that keyboard, never a resized window.
            final height = view.physicalSize.height / view.devicePixelRatio;
            final keyboard = view.viewInsets.bottom / view.devicePixelRatio;
            final lost = (height - chromeHeight - scope.viewport.size.height).clamp(0.0, keyboard);
            if (lost == 0) {
              scope.viewport.centerCard(card);
              return;
            }
            final area = scope.evidence.openArea();
            final target = centeredCardView(
              card.visualBounds,
              Rect.fromLTRB(area.left, area.top, area.right, area.bottom + lost),
            );
            if (target != null) scope.viewport.flyTo(target.$1, target.$2);
          }
        },
      );
    },
  );
  if (scope.mounted &&
      identical(scope.document, d) &&
      !scope.input.contacts.active &&
      context.mounted &&
      ModalRoute.isCurrentOf(context) == true) {
    choice?.call();
  }
}

class _Palette extends StatefulWidget {
  const _Palette(this.commands, this.cardsOnly, this.extensionsOnly, this.canvases, this.search, this.center);
  final bool cardsOnly, extensionsOnly;
  final Future<List<_Command>> Function(String) canvases;
  final List<_Command> commands;
  final List<CanvasCardHit> Function(String) search;
  final ValueChanged<String> center;
  @override
  State<_Palette> createState() => _PaletteState();
}

class _PaletteState extends State<_Palette> {
  String _query = '';
  late List<CanvasCardHit> _cards;
  List<_Command> _remote = [];
  bool _loading = false, _failed = false;
  Timer? _debounce;
  int _version = 0;

  @override
  void initState() {
    super.initState();
    _filter('');
  }

  @override
  void didUpdateWidget(_Palette oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A plugin registry refresh can change command availability. Keep the
    // current remote query and let the panel reconcile the highlighted ID.
    _searchCards();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  String _compact(String input) => input.toLowerCase().replaceAll('−', '-').replaceAll(RegExp(r'\s+'), '');

  void _searchCards() {
    _cards = !widget.extensionsOnly && (widget.cardsOnly || _query.trim().isNotEmpty)
        ? widget.search(_query)
        : const [];
  }

  void _filter(String input) {
    _query = input;
    _searchCards();
    _remote = [];
    _failed = false;
    _loading = !widget.cardsOnly && !widget.extensionsOnly && input.trim().isNotEmpty;
    _debounce?.cancel();
    final version = ++_version;
    if (_loading) _debounce = Timer(Motion.short3, () => _load(version));
  }

  Future<void> _load(int version) async {
    if (_failed) {
      setState(() {
        _failed = false;
        _loading = true;
      });
    }
    try {
      final rows = await widget.canvases(_query);
      if (!mounted || version != _version) return;
      setState(() {
        _loading = false;
        _remote = rows;
      });
    } catch (_) {
      if (!mounted || version != _version) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  CanvasSearchEntry _command(_Command command) => CanvasSearchEntry(
    command.id,
    command.name,
    command.icon,
    command.reason == null ? () => Navigator.pop(context, command.run) : null,
    detail: command.reason ?? '',
    shortcut: command.shortcut,
  );

  @override
  Widget build(BuildContext context) {
    final needle = _compact(_query);
    final center = widget.center;
    final commands = widget.commands.where(
      (item) => _compact(item.name).contains(needle) || item.shortcut.split('/').any((key) => _compact(key) == needle),
    );
    return CanvasSearchPanel(
      fieldKey: const ValueKey('canvas-command-search'),
      hint: widget.cardsOnly ? l10n.studyCanvasFindCards : l10n.studyCanvasCommands,
      action: l10n.canvasSearchRun,
      onClose: () => Navigator.pop(context),
      onQuery: (value) => setState(() => _filter(value)),
      entries: [
        if (commands.isNotEmpty) ...[
          CanvasSearchEntry.header(l10n.canvasSearchCommands),
          for (final command in commands) _command(command),
        ],
        if (_cards.isNotEmpty) ...[
          if (!widget.cardsOnly) CanvasSearchEntry.header(l10n.canvasSearchHere),
          for (final hit in _cards)
            CanvasSearchEntry(
              'card/${hit.id}',
              '',
              Icons.article_outlined,
              () => Navigator.pop(context, () => center(hit.id)),
              card: hit,
            ),
        ],
        if (!widget.cardsOnly && !widget.extensionsOnly && needle.isNotEmpty) ...[
          CanvasSearchEntry.header(
            l10n.canvasSearchOther,
            _loading
                ? l10n.commonLoading
                : !_failed && _remote.isEmpty
                ? l10n.readerNoMatches
                : '',
          ),
          for (final command in _remote) _command(command),
          if (_failed) CanvasSearchEntry.retry('canvases', () => _load(_version)),
        ],
      ],
    );
  }
}

class CanvasViewActions {
  CanvasViewActions(this.scope);
  final CanvasScope scope;
  ViewportBase get viewport => scope.viewport;
  bool visit(bool forward) {
    final d = scope.document!;
    final moved = viewport.motion.visit(
      d,
      forward: forward,
      reduceMotion: MediaQuery.disableAnimationsOf(scope.context),
      isCurrent: () => identical(d, scope.document),
    );
    if (moved) viewport.visibility.clearSearchHit();
    return moved;
  }

  bool fitSelection() {
    final r = scope.edits.boundsOfSelection() ?? scope.edits.regionSelection;
    if (r == null || !r.isFinite || scope.evidence.openArea(mayDismiss: false).isEmpty) {
      return false;
    }
    viewport.fitBounds(r);
    return true;
  }

  void actual() {
    final area = scope.evidence.openArea(mayDismiss: false);
    if (area.isEmpty) return;
    final center = area.center;
    viewport.flyTo(center - viewport.toWorld(center), 1);
  }
}

enum CanvasGroup { edit, organize, learn, extra }

/// A menu may outlive a document save, a plugin reload or another selection.
@immutable
class SelectionContext {
  SelectionContext(CanvasScope scope, StudyDocument d, {required this.clipboard})
    : canvasId = scope.widget.canvasId,
      revision = d.revision,
      edit = d.edit,
      ids = Set.unmodifiable(scope.edits.selection),
      strokes = Set.unmodifiable(scope.edits.detail.strokeIds),
      types = Set.unmodifiable(d.cardsById(scope.edits.selection).map((c) => c.type)),
      sections = Set.unmodifiable({
        for (final c in d.cardsById(scope.edits.selection))
          if (c.isSection) c.id else if (c.sectionId.isNotEmpty) c.sectionId,
      }),
      locked =
          d.cardsById(scope.edits.selection).any((c) => !d.canTransformCard(c)) ||
          scope.edits.detail.strokeIds.any((id) => !d.editable(d.strokeById(id)?.layer ?? '')),
      tool = scope.tools.activeTool,
      writable = d.editable(d.activeLayer),
      busy = scope.edits.selectionBusy || scope.repository.importing,
      region = scope.edits.regionSelection;
  final String canvasId;
  final int revision, edit;
  final Set<String> ids, strokes, types, sections;
  final StudyTool tool;
  final bool writable, locked, busy, clipboard;
  final Rect? region;
  bool get empty => ids.isEmpty && strokes.isEmpty && region == null;
  bool get single => ids.length == 1 && strokes.isEmpty;
  bool get multiple => ids.length > 1;
  bool matches(CanvasScope scope, StudyDocument d) =>
      scope.mounted &&
      identical(scope.document, d) &&
      canvasId == scope.widget.canvasId &&
      // A successful save of exactly this edit promotes its provisional
      // revision. Any other revision transition invalidates the action.
      (d.revision == revision || d.localSave == (d.revision, edit)) &&
      d.edit == edit &&
      tool == scope.tools.activeTool &&
      region == scope.edits.regionSelection &&
      setEquals(ids, scope.edits.selection) &&
      setEquals(strokes, scope.edits.detail.strokeIds) &&
      writable == d.editable(d.activeLayer) &&
      busy == (scope.edits.selectionBusy || scope.repository.importing);
}

enum ActionOutcome { unchanged, committed, stale, disabled, failed }

class CanvasAction {
  CanvasAction(
    this.id,
    this.label,
    this.icon,
    this.run, {
    this.group = CanvasGroup.edit,
    this.disabled,
    this.primary = 0,
    this.shortcut = '',
    this.menu = true,
    this.global = false,
    this.extension = false,
    this.current,
  });
  final String id, label, shortcut;
  final IconData icon;
  final CanvasGroup group;
  final int primary;
  final String? disabled;
  final bool menu, global, extension;
  final bool Function()? current;
  final FutureOr<void> Function() run;
  bool get enabled => disabled == null && (current?.call() ?? true);
}

class CanvasActionRegistry {
  CanvasActionRegistry(this.scope, {bool? clipboard})
    : document = scope.document!,
      selection = SelectionContext(scope, scope.document!, clipboard: clipboard ?? ClipboardAvailability.available);
  final CanvasScope scope;
  final StudyDocument document;
  final SelectionContext selection;
  final _byId = <String, CanvasAction>{};
  Iterable<CanvasAction> get actions => _byId.values;
  CanvasAction? operator [](String id) => _byId[id];
  static final _qualified = RegExp(r'^[^/\s]+/[^/\s]+$');
  bool register(CanvasAction action) {
    if (!_qualified.hasMatch(action.id) ||
        _byId.containsKey(action.id) ||
        action.extension == action.id.startsWith('canvas/')) {
      return false;
    }
    _byId[action.id] = action;
    return true;
  }

  static List<CanvasAction> primary(Iterable<CanvasAction> all, double width) {
    final available = all.where((a) => a.enabled && !a.extension && a.primary > 0).toList()
      ..sort((a, b) => b.primary.compareTo(a.primary));
    return available.take(((width - 58) / 44).floor().clamp(0, 5)).toList();
  }

  static Map<CanvasGroup, List<CanvasAction>> menu(Iterable<CanvasAction> all, {int pluginLimit = 4}) {
    final groups = <CanvasGroup, List<CanvasAction>>{};
    var plugins = 0;
    for (final a in all) {
      if (!a.menu || a.extension && plugins++ >= pluginLimit) continue;
      (groups[a.extension ? CanvasGroup.extra : a.group] ??= []).add(a);
    }
    return {
      for (final g in CanvasGroup.values)
        if (groups.containsKey(g)) g: groups[g]!,
    };
  }

  Future<ActionOutcome> execute(String id) async {
    final action = _byId[id];
    if (action == null || !action.enabled) return ActionOutcome.disabled;
    if (!selection.matches(scope, document)) {
      if (scope.mounted) scope.toast(l10n.studySelectionChanged);
      return ActionOutcome.stale;
    }
    try {
      final committed = await document.runAction(action.run);
      return committed ? ActionOutcome.committed : ActionOutcome.unchanged;
    } catch (e) {
      if (scope.mounted) scope.toast(l10n.studySelectionError(errorText(e)));
      return ActionOutcome.failed;
    }
  }
}
