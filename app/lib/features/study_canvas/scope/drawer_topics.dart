import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../../core/api.dart';
import '../../../l10n/l10n.dart';
import '../../../theme/prefs.dart';
import '../../../theme/tokens.dart';
import '../../../widgets/states.dart';
import '../../../widgets/ui_fabric/fabric_chrome.dart';
import '../model/study_citations.dart';
import '../model/study_document.dart';
import 'canvas_ports.dart';

// Compare stable source coordinates. The same selection may acquire a new
// temporary chip ID or a different field order after a save and reload.
String _focus(Iterable items) => jsonEncode([
  for (final c in items.whereType<Map>())
    [
      c['kind'],
      c['object_id'],
      c['path'],
      c['quote'],
      if (c['anchor'] case final Map anchor)
        for (final key in [
          'objectId',
          'document_id',
          'quote',
          'page',
          'start',
          'end',
          'region',
          'time_start_ms',
          'time_end_ms',
        ])
          anchor[key],
      if (c['kind'] == 'region') c['id'],
    ],
]);

String topicFor(List<Map<String, dynamic>> history, List selection, Object? ambient, String question, String id) {
  if (history.isEmpty ||
      RegExp(r'^(换个话题|另一个问题|新问题|换个问题|new topic\b)', caseSensitive: false).hasMatch(question.trimLeft())) {
    return id;
  }
  final prev = history.last;
  final topic = prev['topicId'] ?? prev['id'];
  for (final t in history.reversed) {
    if ((t['topicId'] ?? t['id']) != topic) break;
    final chips = t['chips'] as List? ?? const [];
    if (selection.isNotEmpty && chips.isNotEmpty) return (_focus(selection) == _focus(chips) ? topic : id) as String;
    if (selection.isEmpty && ambient != null && t['ambient_focus'] != null) {
      return (_focus([ambient]) == _focus([t['ambient_focus']]) ? topic : id) as String;
    }
  }
  if (selection.isNotEmpty) return id;
  return topic as String;
}

List<Map<String, dynamic>> topicTurns(List<Map<String, dynamic>> history) {
  final topic = history.lastOrNull?['topicId'];
  if (topic == null) return [];
  return history
      .where(
        (t) =>
            t['topicId'] == topic &&
            t['state'] == 'done' &&
            t['digest'] != true &&
            t['result']?['recovery_action'] == null,
      )
      .toList();
}

String archiveMarkdown(Iterable<Map> selected) => selected
    .map(
      (t) =>
          '<details>\n<summary>${const HtmlEscape().convert(t['question'] as String)}</summary>\n\n${t['answer']}\n\n</details>',
    )
    .join('\n\n');

mixin DrawerTopics<W extends StatefulWidget> on CanvasDrawerBase<W> {
  @override
  Widget topicActions() {
    final group = topicTurns(turns);
    if (group.length < 2 || busy) return const SizedBox.shrink();
    return Align(
      alignment: Alignment.centerLeft,
      child: TextButton.icon(
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: Space.md),
          minimumSize: const Size(0, 36),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          textStyle: Theme.of(context).textTheme.labelMedium,
        ),
        onPressed: () => _openPanel(group),
        icon: const Icon(Icons.auto_awesome_outlined, size: 16),
        label: Text(l10n.drawerExtract(group.length)),
      ),
    );
  }

  Future<void> _openPanel(List<Map<String, dynamic>> group) async {
    final doc = owner.document;
    if (doc == null || busy) return;
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => DrawerTopicPanel(
        group: group,
        doc: doc,
        canvas: canvas,
        stop: () {
          if (mounted && busy) stop();
        },
        save: (target, rows, saving) => _extract(doc, rows, target, saving),
      ),
    );
    if (mounted && saved != null) {
      owner.toast(
        saved ? l10n.drawerPanelSaved : l10n.studySaveFailed,
        kind: saved ? ToastKind.success : ToastKind.warning,
      );
    }
  }

  Future<bool> _extract(
    StudyDocument doc,
    List<Map<String, dynamic>> group,
    TopicTarget target,
    VoidCallback saving,
  ) async {
    final layer = doc.activeLayer;
    void checkDestination() {
      if (!mounted ||
          doc != owner.document ||
          layer != doc.activeLayer ||
          !doc.editable(layer) ||
          owner.repository.persistence.remotePending ||
          !group.every(turns.contains) ||
          group.first['topicId'] != turns.lastOrNull?['topicId']) {
        throw UserFacingError(l10n.studySelectionChanged);
      }
      if (!doc.canAddObjects()) throw UserFacingError(l10n.studyCardLimit);
    }

    checkDestination();
    if (busy) throw UserFacingError(l10n.drawerBusy);
    final sources = <Map>[...group];
    String body;
    if (target == TopicTarget.archive) {
      body = archiveMarkdown(sources);
    } else {
      final count = turns.length;
      await send(preset: l10n.drawerExtractRequest, intent: 'digest');
      if (!mounted ||
          turns.length != count + 1 ||
          turns.last['state'] != 'done' ||
          turns.last['digest'] != true ||
          turns.last['result']?['recovery_action'] != null) {
        throw UserFacingError(l10n.drawerPanelFailed);
      }
      sources.add(turns.last);
      body = studyCanvasAnswer(turns.last['answer'] as String);
    }
    checkDestination();
    if (body.trim().isEmpty) throw UserFacingError(l10n.drawerPanelFailed);
    final anchors = topicSources(sources, doc, canvas);
    final note = target == TopicTarget.note;
    final original = note
        ? topicPassage(group, doc)
        : anchors.isEmpty
        ? null
        : doc.cardById(anchors.first.objectId);
    if (note && original == null) throw UserFacingError(l10n.studyEvidenceMissing);
    saving();
    // The active drawer ID is reused by New chat. Record just the selected
    // questions and answers under a stable ID, excluding drafts and uploads.
    final archive = 'topic-${studyId()}';
    final history = sources.where((t) => t['digest'] != true).toList();
    final back = Uri(
      scheme: 'coursive',
      host: 'discussion',
      pathSegments: [canvas, archive, group.first['topicId'] as String],
      queryParameters: {'turn': history.map((t) => t['id'] as String).toList()},
    );
    body += '\n\n[${l10n.drawerReturnTopic}]($back)';
    if (utf8.encode(body).length > 800000) {
      throw UserFacingError(l10n.studyCardLimit);
    }
    await api.saveStudyConversation(workspace, archive, {
      'id': archive,
      'version': 2,
      'revision': 0,
      'context_scope': 'selected',
      'turns': [
        for (final t in history)
          {
            for (final key in ['id', 'topicId', 'question', 'answer', 'state']) key: t[key],
          },
      ],
    });
    checkDestination();
    if (note && topicPassage(group, doc) != original) throw UserFacingError(l10n.studyEvidenceMissing);
    final title = (sources.first['question'] as String).characters.take(60).toString();
    final card = StudyCard(
      id: studyId(),
      type: 'text',
      layer: doc.activeLayer,
      title: title,
      rect: owner.drawer.placeNear(original?.visualBounds, Size(note ? 320 : 540, note ? 180 : 520)),
      format: 'markdown',
      text: body,
      sources: anchors,
      generation: note ? 'markdown-annotation' : '',
    );
    doc.checkpoint();
    doc.cards.add(card);
    if (note) owner.scene.setCardCollapsed(card, true);
    doc.changed();
    owner.drawer.revealCard(card);
    return owner.mount.flush();
  }
}

enum TopicTarget { card, note, archive }

List<StudyAnchor> topicSources(Iterable<Map> rows, StudyDocument doc, String canvas) {
  final seen = <String>{};
  final anchors = <StudyAnchor>[];
  for (final row in rows) {
    for (final anchor in studyAnswerSources(row, doc.cards, canvas)) {
      // A selected quote and its citation can carry different temporary IDs.
      final key = anchor.end > anchor.start
          ? jsonEncode([anchor.objectId, anchor.page, anchor.start, anchor.end, anchor.quote])
          : jsonEncode(anchor.json());
      if (seen.add(key)) anchors.add(anchor);
      if (anchors.length == 24) return anchors;
    }
  }
  return anchors;
}

StudyCard? topicPassage(Iterable<Map> rows, StudyDocument doc) {
  for (final turn in rows) {
    for (final chip in (turn['chips'] as List? ?? const []).whereType<Map>()) {
      if (chip['kind'] != 'passage') continue;
      final card = doc.cardById('${chip['object_id'] ?? chip['anchor']?['objectId'] ?? ''}');
      if (card != null && doc.visible(card.layer)) return card;
    }
  }
  return null;
}

/// The host summarizes the full topic. Only a verbatim local archive can
/// filter turns; switching to summary mode always previews the full set.
class DrawerTopicPanel extends StatefulWidget {
  const DrawerTopicPanel({
    super.key,
    required this.group,
    required this.doc,
    required this.canvas,
    required this.save,
    required this.stop,
  });

  final List<Map<String, dynamic>> group;
  final StudyDocument doc;
  final String canvas;
  final Future<bool> Function(TopicTarget target, List<Map<String, dynamic>> rows, VoidCallback saving) save;
  final VoidCallback stop;

  @override
  State<DrawerTopicPanel> createState() => _DrawerTopicPanelState();
}

class _DrawerTopicPanelState extends State<DrawerTopicPanel> {
  TopicTarget _target = TopicTarget.card;
  late final _selected = widget.group.toSet();
  bool _busy = false, _saving = false;
  String? _error;

  void _toggle(Map<String, dynamic> row) {
    setState(() {
      if (!_selected.remove(row)) _selected.add(row);
      _error = null;
    });
  }

  Future<void> _confirm(List<Map<String, dynamic>> rows) async {
    if (_busy || rows.isEmpty) return;
    setState(() {
      _busy = true;
      _saving = _target == TopicTarget.archive;
      _error = null;
    });
    try {
      final saved = await widget.save(_target, rows, () {
        if (mounted) setState(() => _saving = true);
      });
      if (mounted) Navigator.pop(context, saved);
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = errorText(error, fallback: _saving ? l10n.drawerSaveFailed : l10n.drawerPanelFailed);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final tt = theme.textTheme;
    final archive = _target == TopicTarget.archive;
    final rows = archive ? widget.group.where(_selected.contains).toList() : widget.group;
    final anchors = topicSources(rows, widget.doc, widget.canvas);
    final hasPassage = topicPassage(widget.group, widget.doc) != null;
    final labels = {
      TopicTarget.card: l10n.drawerPanelCard,
      TopicTarget.note: l10n.drawerPanelNote,
      TopicTarget.archive: l10n.drawerPanelArchive,
    };
    final hint = switch (_target) {
      TopicTarget.card => l10n.drawerPanelCardHint,
      TopicTarget.note => l10n.drawerPanelNoteHint,
      TopicTarget.archive => l10n.drawerPanelArchiveHint,
    };
    return PopScope(
      canPop: !_busy,
      child: Dialog(
        key: const ValueKey('drawer-topic-panel'),
        insetPadding: const EdgeInsets.all(Space.lg),
        shape: RoundedSuperellipseBorder(borderRadius: Corners.all(Corners.xl)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520, maxHeight: 660),
          child: Padding(
            padding: const EdgeInsets.all(Space.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Space.md,
              children: [
                Row(
                  spacing: Space.sm,
                  children: [
                    FabricBadge(Icons.auto_awesome_outlined, cs.primaryContainer, cs.onPrimaryContainer),
                    Expanded(child: Text(l10n.drawerExtract(widget.group.length), style: tt.titleMedium)),
                  ],
                ),
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: Space.sm,
                      children: [
                        SegmentedButton<TopicTarget>(
                          showSelectedIcon: false,
                          expandedInsets: EdgeInsets.zero,
                          style: SegmentedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: Space.xs),
                            textStyle: tt.labelMedium,
                          ),
                          segments: [
                            for (final entry in labels.entries)
                              ButtonSegment(
                                value: entry.key,
                                enabled: entry.key != TopicTarget.note || hasPassage,
                                tooltip: entry.key == TopicTarget.note && !hasPassage
                                    ? l10n.drawerPanelNoteDisabled
                                    : entry.value,
                                label: Text(entry.value, maxLines: 1, overflow: TextOverflow.ellipsis),
                              ),
                          ],
                          selected: {_target},
                          onSelectionChanged: _busy
                              ? null
                              : (selected) => setState(() {
                                  _target = selected.single;
                                  _error = null;
                                }),
                        ),
                        Text(hint, style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                        Text('${l10n.drawerPanelPreview} · ${rows.length}', style: tt.labelLarge),
                        for (final row in widget.group) _preview(context, row, archive),
                        Text('${l10n.drawerPanelSources} · ${anchors.length}', style: tt.labelLarge),
                        if (anchors.isEmpty)
                          Text(l10n.drawerPanelNoSources, style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                        for (final anchor in anchors) _source(context, anchor),
                      ],
                    ),
                  ),
                ),
                if (_error != null) Text(_error!, style: tt.bodySmall?.copyWith(color: cs.error)),
                if (_busy) ...[
                  const LinearProgressIndicator(),
                  Row(
                    children: [
                      Expanded(
                        child: Text(_saving ? l10n.drawerPanelSaving : l10n.drawerPanelProgress, style: tt.labelLarge),
                      ),
                      if (!_saving) TextButton(onPressed: widget.stop, child: Text(l10n.commonStop)),
                    ],
                  ),
                ] else
                  OverflowBar(
                    alignment: MainAxisAlignment.end,
                    spacing: Space.sm,
                    children: [
                      TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.commonCancel)),
                      FilledButton(
                        onPressed: rows.isEmpty ? null : () => _confirm(rows),
                        child: Text(switch (_target) {
                          TopicTarget.card => l10n.drawerDigestCard,
                          TopicTarget.note => l10n.drawerDigestNote,
                          TopicTarget.archive => l10n.commonSave,
                        }),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _preview(BuildContext context, Map<String, dynamic> row, bool archive) {
    final theme = Theme.of(context);
    final active = !archive || _selected.contains(row);
    final cs = theme.colorScheme;
    final answer = studyPlainAnswer('${row['answer'] ?? ''}')
        .replaceAll(RegExp(r'^~~~[^\n]*|^```[^\n]*', multiLine: true), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return Material(
      color: active ? cs.surfaceContainerLow : cs.surface,
      shape: fabricSurface(context, radius: Corners.md).shape,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: !archive || _busy ? null : () => _toggle(row),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.sm),
          child: Row(
            spacing: Space.sm,
            children: [
              if (archive)
                Checkbox(
                  key: ValueKey('drawer-archive-${row['id']}'),
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  visualDensity: VisualDensity.compact,
                  value: active,
                  onChanged: _busy ? null : (_) => _toggle(row),
                ),
              Expanded(
                child: Column(
                  spacing: Space.xs,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '${row['question']}',
                      style: theme.textTheme.labelLarge?.copyWith(color: active ? cs.onSurface : cs.onSurfaceVariant),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      answer,
                      style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _source(BuildContext context, StudyAnchor anchor) {
    final theme = Theme.of(context);
    final title = widget.doc.cardById(anchor.objectId)?.title ?? '';
    final label = [
      title.isEmpty ? l10n.studySourceShow : title,
      if (anchor.page > 0) 'P${anchor.page}',
      if (anchor.quote.isNotEmpty) '“${anchor.quote}”',
    ].join(' · ');
    return Row(
      spacing: Space.sm,
      children: [
        Icon(Icons.link_rounded, size: 16, color: theme.colorScheme.primary),
        Expanded(
          child: Text(label, style: theme.textTheme.bodySmall, maxLines: 2, overflow: TextOverflow.ellipsis),
        ),
      ],
    );
  }
}

/// The drawer's width and scroll position. A resize keeps the turn being read
/// in place.
mixin DrawerFrame<W extends StatefulWidget> on CanvasDrawerBase<W> {
  VoidCallback? get onWidthChanged;
  double? _dragWidth;
  @override
  double prefWidth = 0;
  @override
  bool resizing = false;
  @override
  bool resizeHover = false;
  final _turnKeys = <String, GlobalKey>{};
  @override
  String? anchorTurnId;
  @override
  bool showScrollDown = false;

  @override
  GlobalKey turnKey(String id) => _turnKeys.putIfAbsent(id, GlobalKey.new);
  void forgetTurnKeys() => _turnKeys.clear();

  @override
  double drawerWidth(double width) {
    if (width <= 420) return width;
    final maxW = math.max(360.0, math.min(680.0, width * 0.65));
    final custom = _dragWidth ?? (prefWidth > 0 ? prefWidth : null);
    if (custom != null) return custom.clamp(340.0, maxW);
    return math.min(width, (width * .38).clamp(360.0, 420.0));
  }

  @override
  void setResizeHover(bool hover) {
    if (resizeHover != hover) setState(() => resizeHover = hover);
  }

  @override
  void resizeDrawer(double delta, double viewportWidth) {
    if (viewportWidth <= 420) return;
    final maxW = math.max(360.0, math.min(680.0, viewportWidth * 0.65));
    final current = drawerWidth(viewportWidth);
    final anchor = _turnKeys[anchorTurnId]?.currentContext?.findRenderObject();
    final viewport = anchor == null ? null : RenderAbstractViewport.maybeOf(anchor);
    final position = scroll.hasClients ? scroll.position : null;
    final previous = viewport != null && anchor is RenderBox && position != null
        ? viewport.getOffsetToReveal(anchor, 0).offset - position.pixels
        : null;
    if (previous != null &&
        anchor is RenderBox &&
        previous + anchor.size.height > 0 &&
        previous < position!.viewportDimension) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !scroll.hasClients || !anchor.attached || !viewport!.attached) {
          return;
        }
        final target = viewport.getOffsetToReveal(anchor, 0).offset - previous;
        scroll.jumpTo(target.clamp(scroll.position.minScrollExtent, scroll.position.maxScrollExtent));
      });
    }
    setState(() {
      resizing = true;
      _dragWidth = (current - delta).clamp(340.0, maxW);
    });
    onWidthChanged?.call();
  }

  @override
  void finishResizeDrawer(UiPrefs? prefs) {
    final next = _dragWidth;
    setState(() {
      resizing = false;
      if (next != null) prefWidth = next;
      _dragWidth = null;
    });
    if (next != null && prefs != null) {
      prefs.update((p) => p.drawerWidth = next);
    }
  }

  void updateScrollDown() {
    if (!mounted || !scroll.hasClients) return;
    final pos = scroll.position;
    final far = pos.maxScrollExtent - pos.pixels > 48;
    if (far != showScrollDown) setState(() => showScrollDown = far);
  }

  void scheduleScrollCheck() => WidgetsBinding.instance.addPostFrameCallback((_) => updateScrollDown());

  void scrollToTurn(String id, {bool jumped = false}) => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted) return;
    final ctx = _turnKeys[id]?.currentContext;
    if (ctx != null) {
      unawaited(
        Scrollable.ensureVisible(
          ctx,
          alignment: 0.0,
          duration: Motion.durationOf(context, Motion.short4),
          curve: Curves.easeOutCubic,
        ).whenComplete(updateScrollDown),
      );
    } else if (!jumped && scroll.hasClients) {
      scroll.jumpTo(scroll.position.maxScrollExtent);
      scrollToTurn(id, jumped: true);
    } else {
      updateScrollDown();
    }
  });

  @override
  void scrollToBottom() {
    if (!mounted || !scroll.hasClients) return;
    final target = scroll.position.maxScrollExtent;
    final dur = Motion.durationOf(context, Motion.short4);
    if (dur == Duration.zero) {
      scroll.jumpTo(target);
      updateScrollDown();
    } else {
      unawaited(scroll.animateTo(target, duration: dur, curve: Curves.easeOutCubic).whenComplete(updateScrollDown));
    }
  }
}
