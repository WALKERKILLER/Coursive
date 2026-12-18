import 'canvas_ports.dart';
import '../../core/api.dart';
import '../../core/reference_navigation.dart';
import '../../core/study_reference.dart';
import '../../l10n/l10n.dart';
import '../../theme/tokens.dart';
import '../../widgets/states.dart';

import 'dart:async';

import 'package:flutter/material.dart';

import 'study_document.dart';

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
    try {
      final result = await widget.api.forkCard(
        canvasId,
        hit['canvas_id'] as String,
        hit['card_id'] as String,
      );
      if (!mounted || document != d) return;
      if (!d.editable(d.activeLayer)) {
        throw StateError(l10n.studyLayerUnavailable);
      }
      final rows = (result['objects'] as List).cast<Map>();
      final ink = (result['strokes'] as List? ?? []).cast<Map>();
      if (rows.isEmpty) return;
      if (d.cards.length + rows.length > 2000 || d.strokes.length + ink.length > 29000) {
        throw StateError(l10n.studyCardLimit);
      }
      final card = StudyCard.fromJson({...rows.first, 'layer': d.activeLayer});
      final delta = canvasScope.viewport.visibleWorld.center - card.rect.center;
      d.checkpoint();
      card.rect = card.rect.shift(delta);
      d.cards.add(card);
      for (final row in ink) {
        final s = StudyStroke.fromJson({...row, 'layer': d.activeLayer});
        d.strokes.add(
          StudyStroke(
            id: s.id,
            layer: s.layer,
            gesture: s.gesture,
            anchor: s.anchor,
            page: s.page,
            points: [for (final p in s.points) InkPoint(p.p + delta, p.pressure)],
            color: s.color,
            width: s.width,
            tool: s.tool,
            brush: s.brush,
          ),
        );
      }
      selection
        ..clear()
        ..add(card.id);
      d.changed();
    } catch (e) {
      if (mounted) {
        toast(l10n.studyForkCardFailed('$e'), kind: ToastKind.error);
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
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              hintText: l10n.studyForkCardHint,
            ),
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
                          title: Text(
                            h['title'] as String? ?? '',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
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
