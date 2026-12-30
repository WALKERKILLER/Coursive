import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../l10n/l10n.dart';
import '../../../theme/tokens.dart';
import '../../../widgets/ui_fabric/fabric_chrome.dart';
import '../../assistant/attachment_composer.dart';
import '../ink/study_ink_alignment.dart';
import '../model/study_citations.dart';
import '../model/study_document.dart';
import 'canvas_ports.dart';

/// The editor and the controls use independent lines. Only the mode name
/// yields space to the counter, so the send target never moves sideways.
class DrawerComposer extends StatefulWidget {
  const DrawerComposer({
    super.key,
    required this.input,
    required this.tray,
    required this.mode,
    required this.voice,
    required this.onChanged,
    required this.submit,
    required this.busy,
    this.cancel,
  });

  final TextEditingController input;
  final Widget tray, mode, voice;
  final ValueChanged<String> onChanged;
  final VoidCallback? submit, cancel;
  final bool busy;

  static const limit = 4000;

  @override
  State<DrawerComposer> createState() => _DrawerComposerState();
}

class _DrawerComposerState extends State<DrawerComposer> {
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  VoidCallback? get _send {
    final value = widget.input.value;
    if (widget.busy ||
        value.text.trim().isEmpty ||
        value.text.characters.length > DrawerComposer.limit ||
        value.composing.isValid && !value.composing.isCollapsed) {
      return null;
    }
    return widget.submit;
  }

  Widget _editor(BuildContext context) {
    final field = CallbackShortcuts(
      bindings: {
        // The IME owns Return until a candidate has been committed.
        const SingleActivator(LogicalKeyboardKey.enter): () => _send?.call(),
        const SingleActivator(LogicalKeyboardKey.numpadEnter): () => _send?.call(),
      },
      child: TextField(
        key: const ValueKey('drawer-input'),
        focusNode: _focus,
        controller: widget.input,
        maxLines: 5,
        minLines: 1,
        maxLength: DrawerComposer.limit,
        maxLengthEnforcement: MaxLengthEnforcement.truncateAfterCompositionEnds,
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(height: 1.5),
        textInputAction: TextInputAction.newline,
        onChanged: widget.onChanged,
        decoration: InputDecoration(
          hintText: l10n.drawerCompactAsk,
          counterText: '',
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          filled: false,
          isDense: true,
          visualDensity: VisualDensity.standard,
          hintMaxLines: 1,
          contentPadding: const EdgeInsets.symmetric(horizontal: Space.sm, vertical: Space.sm),
        ),
      ),
    );
    final duration = Motion.durationOf(context, Motion.short4);
    return duration == Duration.zero
        ? field
        : AnimatedSize(duration: duration, curve: Motion.emphasized, alignment: Alignment.topLeft, child: field);
  }

  Widget _controls(BuildContext context) {
    final theme = Theme.of(context);
    final action = IconButton.styleFrom(
      fixedSize: const Size.square(28),
      minimumSize: Size.zero,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.standard,
      padding: EdgeInsets.zero,
      shape: const CircleBorder(),
      iconSize: 18,
    );
    return SizedBox(
      key: const ValueKey('drawer-controls'),
      height: 36,
      child: Row(
        spacing: Space.xs,
        children: [
          AttachmentButton(
            style: IconButton.styleFrom(
              minimumSize: Size.zero,
              fixedSize: const Size.square(36),
              visualDensity: VisualDensity.standard,
              padding: EdgeInsets.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              iconSize: 18,
            ),
          ),
          Expanded(
            child: Align(alignment: Alignment.centerLeft, child: widget.mode),
          ),
          ListenableBuilder(
            listenable: widget.input,
            builder: (_, _) {
              final left = DrawerComposer.limit - widget.input.text.characters.length;
              if (left > 200) return const SizedBox.shrink();
              return Tooltip(
                message: l10n.drawerRemaining(left),
                child: Text(
                  '$left',
                  key: const ValueKey('drawer-counter'),
                  style: fabricFigures(
                    theme.textTheme.labelSmall!.copyWith(
                      color: left <= 0 ? theme.colorScheme.error : theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              );
            },
          ),
          SizedBox.square(dimension: 36, child: widget.voice),
          SizedBox.square(
            dimension: 36,
            child: Center(
              child: ListenableBuilder(
                listenable: widget.input,
                builder: (_, _) => widget.busy
                    ? IconButton.filledTonal(
                        key: const ValueKey('drawer-stop'),
                        style: action,
                        tooltip: l10n.commonStop,
                        onPressed: widget.cancel,
                        icon: const Icon(Icons.stop_rounded),
                      )
                    : IconButton.filled(
                        key: const ValueKey('drawer-send'),
                        style: action,
                        tooltip: l10n.drawerSend,
                        onPressed: _send,
                        icon: const Icon(Icons.arrow_upward_rounded),
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: _focus,
      builder: (context, child) => AnimatedContainer(
        key: const ValueKey('drawer-composer'),
        duration: Motion.durationOf(context, Motion.short3),
        curve: Motion.standard,
        decoration: ShapeDecoration(
          color: fabricSurface(context, tint: 1.4).color,
          shape: RoundedSuperellipseBorder(
            borderRadius: Corners.all(Corners.lgIncreased),
            side: BorderSide(color: _focus.hasFocus ? cs.primary.withValues(alpha: .7) : cs.outlineVariant),
          ),
        ),
        padding: const EdgeInsets.symmetric(horizontal: Space.sm, vertical: Space.xs),
        child: child,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [widget.tray, _editor(context), _controls(context)],
      ),
    );
  }
}

typedef DrawerShortcut = Map<String, dynamic>;

bool _target(StudyDocument doc, StudyCard card) =>
    card.type == 'text' && card.generation.isEmpty && !card.importControl && doc.editable(card.layer);

Map<String, String> get _scopes => {
  'all': l10n.drawerShortcutAll,
  'quote': l10n.drawerShortcutQuote,
  'video': l10n.drawerShortcutVideo,
  'ink': l10n.drawerShortcutInk,
};
Map<String, String> get _modes => {
  'reply': l10n.drawerShortcutReply,
  'transcribe': l10n.inkFairCopy,
  'widget': l10n.drawerDemo,
  'collect': l10n.drawerShortcutCollect,
};

bool validShortcut(DrawerShortcut row) {
  bool short(Object? s, int max) => s is String && s.trim().isNotEmpty && s.runes.length <= max;
  return short(row['label'], 24) &&
      short(row['promptTemplate'], 2000) &&
      _scopes.containsKey(row['scope']) &&
      _modes.containsKey(row['outputMode']) &&
      (row['outputMode'] != 'collect' || short(row['target'], 100));
}

List<DrawerShortcut> defaultShortcuts() => [
  for (final (label, scope, mode, intent) in [
    (l10n.drawerDemo, 'all', 'widget', null),
    (l10n.drawerTranslateIntent, 'quote', 'reply', 'translate'),
    (l10n.drawerParseIntent, 'quote', 'reply', 'parse'),
    (l10n.drawerLogicIntent, 'quote', 'reply', 'logic'),
    (l10n.drawerHintIntent, 'ink', 'reply', 'hint'),
    (l10n.drawerCheckIntent, 'ink', 'reply', 'check'),
    (l10n.drawerSolveIntent, 'ink', 'reply', 'solve'),
    (l10n.inkFairCopy, 'ink', 'transcribe', null),
    (l10n.drawerExplainIntent, 'video', 'reply', 'explain'),
    (l10n.drawerExampleIntent, 'video', 'reply', 'example'),
    (l10n.drawerQuizIntent, 'video', 'reply', 'quiz'),
  ])
    {'label': label, 'scope': scope, 'promptTemplate': label, 'outputMode': mode, 'intent': ?intent},
];

List<DrawerShortcut> restoredShortcuts(List<DrawerShortcut> rows) {
  final defaults = defaultShortcuts();
  return [
    ...defaults,
    for (final row in rows)
      if (!defaults.any((d) => d['label'] == row['label'] && d['promptTemplate'] == row['promptTemplate'])) row,
  ];
}

Future<List<DrawerShortcut>> readShortcuts(String canvas) async {
  final p = await SharedPreferences.getInstance();
  final list = p.getStringList('canvas.shortcuts.$canvas');
  if (list == null) {
    final defaults = defaultShortcuts();
    await writeShortcuts(canvas, defaults);
    return defaults;
  }
  final result = <DrawerShortcut>[];
  for (final entry in list) {
    try {
      final row = jsonDecode(entry);
      if (row is DrawerShortcut && validShortcut(row)) {
        // Earlier defaults embedded an emoji unsupported by several CJK faces.
        if (row['outputMode'] == 'widget' &&
            row['promptTemplate'] == row['label'] &&
            row['label'] == '✨ ${l10n.drawerDemo}') {
          row['label'] = row['promptTemplate'] = l10n.drawerDemo;
        }
        result.add(row);
      }
    } on FormatException {
      continue;
    }
  }
  return result;
}

Future<bool> writeShortcuts(String canvas, List<DrawerShortcut> rows) async {
  final p = await SharedPreferences.getInstance();
  return p.setStringList('canvas.shortcuts.$canvas', rows.map(jsonEncode).toList());
}

class DrawerShortcutManager extends StatefulWidget {
  const DrawerShortcutManager({super.key, required this.rows, required this.doc});
  final List<DrawerShortcut> rows;
  final StudyDocument doc;
  @override
  State<DrawerShortcutManager> createState() => _ManagerState();
}

class _ManagerState extends State<DrawerShortcutManager> {
  late final rows = List.of(widget.rows);
  Future<void> _edit([int? i]) async {
    final value = await showDialog<DrawerShortcut>(
      context: context,
      builder: (_) => _EditShortcut(doc: widget.doc, initial: i == null ? null : rows[i]),
    );
    if (!mounted || value == null) return;
    setState(() {
      if (i == null) {
        rows.add(value);
      } else {
        rows[i] = value;
      }
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(l10n.drawerManageShortcuts),
    content: SizedBox(
      width: 420,
      child: ListView(
        shrinkWrap: true,
        children: [
          for (final (i, row) in rows.indexed)
            ListTile(
              title: Text(row['label'] as String),
              subtitle: Text('${_scopes[row['scope']]} · ${_modes[row['outputMode']]}'),
              onTap: () => _edit(i),
              trailing: IconButton(
                icon: Icon(Icons.delete_outline, size: 18, color: Theme.of(context).colorScheme.error),
                tooltip: l10n.commonDelete,
                onPressed: () => setState(() => rows.removeAt(i)),
              ),
            ),
          ListTile(leading: const Icon(Icons.add, size: 18), title: Text(l10n.drawerNewShortcut), onTap: _edit),
          ListTile(
            leading: const Icon(Icons.restore_rounded, size: 18),
            title: Text(l10n.drawerDefaults),
            onTap: () => setState(() {
              final restored = restoredShortcuts(rows);
              rows
                ..clear()
                ..addAll(restored);
            }),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.commonCancel)),
      FilledButton(onPressed: () => Navigator.pop(context, rows), child: Text(l10n.commonSave)),
    ],
  );
}

class _EditShortcut extends StatefulWidget {
  const _EditShortcut({required this.doc, this.initial});
  final StudyDocument doc;
  final DrawerShortcut? initial;
  @override
  State<_EditShortcut> createState() => _EditShortcutState();
}

class _EditShortcutState extends State<_EditShortcut> {
  late String label = (widget.initial?['label'] ?? '') as String,
      template = (widget.initial?['promptTemplate'] ?? '') as String;
  late String scope = (widget.initial?['scope'] ?? 'all') as String,
      mode = (widget.initial?['outputMode'] ?? 'reply') as String;
  late String? target = widget.initial?['target'] as String?;
  @override
  Widget build(BuildContext context) {
    final targets = {
      for (final c in widget.doc.cards)
        if (_target(widget.doc, c))
          c.id: c.title.isNotEmpty
              ? c.title
              : c.text.isEmpty
              ? c.id
              : c.text.characters.take(48).toString(),
    };
    final value = <String, dynamic>{
      'label': label.trim(),
      'scope': scope,
      'promptTemplate': template.trim(),
      'outputMode': mode,
      if (mode == 'collect' && targets.containsKey(target)) 'target': target,
    };
    Widget choice(String title, Map<String, String> options, String? current, ValueChanged<String> update) =>
        DropdownButtonFormField<String>(
          decoration: InputDecoration(labelText: title),
          isExpanded: true,
          initialValue: options.containsKey(current) ? current : null,
          items: [
            for (final e in options.entries)
              DropdownMenuItem(
                value: e.key,
                child: Text(e.value, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (v) {
            if (v != null) setState(() => update(v));
          },
        );
    return AlertDialog(
      title: Text(widget.initial == null ? l10n.drawerNewShortcut : l10n.drawerShortcutEdit),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: Space.sm,
            children: [
              TextFormField(
                initialValue: label,
                decoration: InputDecoration(labelText: l10n.drawerShortcutLabel),
                maxLength: 24,
                onChanged: (v) => setState(() => label = v),
              ),
              choice(l10n.drawerShortcutScope, _scopes, scope, (v) => scope = v),
              TextFormField(
                initialValue: template,
                minLines: 3,
                maxLines: 6,
                maxLength: 2000,
                decoration: InputDecoration(labelText: l10n.drawerShortcutTemplate),
                onChanged: (v) => setState(() => template = v),
              ),
              choice(l10n.drawerShortcutMode, _modes, mode, (v) => mode = v),
              if (mode == 'collect') choice(l10n.drawerShortcutTarget, targets, target, (v) => target = v),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.commonCancel)),
        FilledButton(
          onPressed: validShortcut(value) ? () => Navigator.pop(context, value) : null,
          child: Text(l10n.commonSave),
        ),
      ],
    );
  }
}

// Append once to the originally selected card. An archived turn can be
// restored or retried without replaying a local edit.
bool collectDrawerAnswer(
  StudyDocument doc,
  String canvas,
  StudyCard? target,
  Map turn,
  Iterable<Map> focus,
  Iterable<Map> snapshots,
) {
  final answer = studyCanvasAnswer('${turn['answer'] ?? ''}').trim();
  if (turn['result']?['recovery_action'] != null ||
      target == null ||
      doc.cardById(target.id) != target ||
      !_target(doc, target) ||
      answer.trim().isEmpty) {
    return false;
  }
  final anchors = <StudyAnchor>[];
  final links = <String>{};
  final sources = studyAnswerSources(
    {
      ...turn,
      'chips': [
        for (final row in focus)
          if (row['object_id'] != null && row['kind'] != 'lesson' && row['kind'] != 'courseware') row,
        for (final snapshot in snapshots) {'kind': 'region', 'anchor': snapshot},
      ],
    },
    doc.cards,
    canvas,
  );
  for (final source in sources) {
    if (source.objectId == target.id || utf8.encode(source.quote).length > 8000) {
      continue;
    }
    final ink = source.kind == 'ink' && source.strokeIds.isNotEmpty;
    final id = ink ? source.strokeIds.first : source.objectId;
    final card = doc.cardById(id);
    if (ink) {
      final stroke = doc.strokeById(id);
      if (stroke == null || !doc.visible(stroke.layer)) continue;
    } else if (card == null || !doc.visible(card.layer)) {
      continue;
    }
    final kind = ink
        ? 'ink'
        : switch (card?.type) {
            'pdfdoc' || 'pdf' => 'pdf',
            'lecture' || 'video' => 'video',
            'image' => 'image',
            _ => 'text',
          };
    final a = StudyAnchor.fromJson({
      ...source.json(),
      'kind': kind,
      if (source.id.isEmpty || source.id == 'null') 'id': studyId(),
      if (kind == 'pdf' && source.page == 0 && card != null) 'page': card.page,
    });
    final params = {
      if (ink) 'ink': '1',
      if (a.page > 0) 'page': '${a.page}',
      if (kind == 'video') 't': '${a.timeStartMs ~/ 1000}',
    };
    links.add(
      Uri(
        scheme: 'coursive',
        host: 'canvas',
        pathSegments: [canvas, id],
        queryParameters: params.isEmpty ? null : params,
      ).toString(),
    );
    anchors.add(a);
  }
  if (links.isEmpty || target.sources.length + anchors.length > 2002) {
    return false;
  }
  final text = [
    if (target.text.isNotEmpty) target.text,
    answer.trim(),
    [for (final (index, uri) in links.indexed) '[${l10n.drawerShortcutSource} ${index + 1}](<$uri>)'].join(' · '),
  ].join('\n\n');
  if (utf8.encode(text).length > 800000) return false;
  doc.checkpoint();
  target.text = text;
  target.format = 'markdown';
  target.sources = [...target.sources, ...anchors];
  doc.changed();
  return true;
}

/// Mounted inside the drawer's overlay; only the four handles take hits.
class InkPreview extends StatelessWidget {
  const InkPreview(this.owner, this.ink, this.onChange, {super.key});
  final CanvasScope owner;
  final InkCluster ink;
  final ValueChanged<InkCluster> onChange;
  @override
  Widget build(BuildContext context) {
    final viewport = owner.viewport;
    final color = Theme.of(context).colorScheme.primary;
    return Positioned.fill(
      child: ListenableBuilder(
        listenable: Listenable.merge([viewport.cameraRevision, owner.document]),
        builder: (context, _) {
          final d = owner.document;
          if (d == null || ink.live(d).isEmpty) return const SizedBox.shrink();
          final r = Rect.fromPoints(viewport.toScreen(ink.bounds.topLeft), viewport.toScreen(ink.bounds.bottomRight));
          final corners = [r.topLeft, r.topRight, r.bottomRight, r.bottomLeft];
          return Stack(
            children: [
              Positioned.fill(
                child: IgnorePointer(
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(begin: .26, end: .09),
                    duration: const Duration(milliseconds: 420),
                    builder: (_, alpha, _) => CustomPaint(painter: _InkFrame(r, color, alpha)),
                  ),
                ),
              ),
              for (final (i, p) in corners.indexed)
                Positioned(
                  left: p.dx - 14,
                  top: p.dy - 14,
                  child: Listener(
                    behavior: HitTestBehavior.opaque,
                    onPointerMove: (event) {
                      final moving = p + event.delta;
                      final other = corners[(i + 2) % 4];
                      final next = Rect.fromPoints(viewport.toWorld(moving), viewport.toWorld(other));
                      if (next.shortestSide * d.zoom >= 12) {
                        onChange(ink.crop(next));
                      }
                    },
                    child: SizedBox.square(dimension: 28, child: Icon(Icons.circle, color: color, size: 14)),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _InkFrame extends CustomPainter {
  _InkFrame(this.rect, this.color, this.alpha);
  final Rect rect;
  final Color color;
  final double alpha;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(rect, Paint()..color = color.withValues(alpha: alpha));
    final pen = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    final path = Path()..addRect(rect);
    for (final metric in path.computeMetrics()) {
      final stride = math.max(10.0, metric.length / 3000);
      for (double pos = 0; pos < metric.length; pos += stride) {
        canvas.drawPath(metric.extractPath(pos, pos + stride * .6), pen);
      }
    }
  }

  @override
  bool shouldRepaint(_InkFrame old) => rect != old.rect || old.alpha != alpha || old.color != color;
}
