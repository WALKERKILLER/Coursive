import 'canvas_config.dart';
import 'canvas_ports.dart';
import '../../l10n/l10n.dart';
import '../../theme/tokens.dart';

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'study_document.dart';
import 'study_ink_cluster.dart';
import 'study_snapshot_capture.dart' show captureInk;

mixin CanvasDrawerWorkspace<W extends StatefulWidget> on CanvasDrawerBase<W> {
  @override
  InkCluster? previewInk;
  @override
  void resizeInk(InkCluster? value) => setState(() => previewInk = value);

  List<StudyCard> get _candidates {
    final d = owner.document;
    if (d == null ||
        owner.reader.focusedMaterial != null ||
        owner.edits.detail.objectId != null ||
        owner.edits.selection.isNotEmpty ||
        chips.any((c) => c['object_id'] != null)) {
      return [];
    }
    return nearbyMaterial(d, owner.viewport.visibleWorld, InkJournal.of(d).recent(d)?.last);
  }

  Future<void> _addInk(InkCluster ink) async {
    final d = owner.document;
    if (d == null) return;
    try {
      final shot = await captureInk(d, ink);
      if (!mounted || owner.document != d || previewInk != ink) return;
      final id = studyId();
      attach([
        {
          'id': id,
          'kind': 'region',
          'label': l10n.drawerRecentInk,
          'anchor': StudyAnchor(id: id, objectId: '', kind: 'ink', region: ink.bounds).json(),
        },
      ], shot);
      if (snapshots.containsKey(id)) resizeInk(null);
    } catch (e) {
      if (mounted) owner.toast('$e');
    }
  }

  @override
  Widget suggestions() {
    final d = owner.document;
    if (d == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: Listenable.merge([d, owner.viewport.cameraRevision]),
      builder: (context, _) {
        final recent = InkJournal.of(d).recent(d);
        final candidates = _candidates;
        final chip = chips.lastOrNull ?? ambientFocus;
        final type = d.cardById(chip?['object_id'] as String? ?? '')?.type;
        final ink = chips.any((c) => c['kind'] == 'region');
        final video = type == 'lecture' || type == 'video' || chip?['kind'] == 'lesson';
        final actions = ink
            ? {
                'hint': l10n.drawerHintIntent,
                'check': l10n.drawerCheckIntent,
                'solve': l10n.drawerSolveIntent,
              }
            : video
            ? {
                'explain': l10n.drawerExplainIntent,
                'example': l10n.drawerExampleIntent,
                'quiz': l10n.drawerQuizIntent,
              }
            : chip != null
            ? {
                'translate': l10n.drawerTranslateIntent,
                'parse': l10n.drawerParseIntent,
                'logic': l10n.drawerLogicIntent,
              }
            : <String, String>{};
        Widget button(String label, VoidCallback tap) => ActionChip(
          visualDensity: VisualDensity.compact,
          label: Text(label),
          onPressed: busy ? null : tap,
        );
        final preview = previewInk;
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            spacing: 6,
            children: [
              if (preview != null) ...[
                button(l10n.drawerConfirmInk, () => _addInk(preview)),
                button(l10n.drawerLasso, () {
                  resizeInk(null);
                  owner.edits.lassoRectangle = false;
                  owner.tools.chooseTool(StudyTool.region);
                  dismiss();
                }),
                button(l10n.commonCancel, () => resizeInk(null)),
              ] else ...[
                if (recent != null && !ink) button('+ ${l10n.drawerRecentInk}', () => resizeInk(recent)),
                if (candidates.length > 1)
                  for (final card in candidates)
                    button(_cardFocus(card)['label'] as String, () => attach([_cardFocus(card)], null)),
                for (final action in actions.entries)
                  button(action.value, () {
                    if (ink && (!visuals || snapshots.keys.any((id) => !approvedImages.contains(id)))) {
                      owner.toast(l10n.drawerApproveInk);
                      return;
                    }
                    send(preset: action.value, intent: action.key);
                  }),
              ],
            ],
          ),
        );
      },
    );
  }

  Map<String, dynamic> _cardFocus(StudyCard card, {int? selectedPage, bool followSelection = false}) {
    final detail = owner.edits.detail, body = card.contentText;
    final passage =
        followSelection &&
        detail.objectId == card.id &&
        detail.end > detail.start &&
        detail.start >= 0 &&
        detail.end <= body.length;
    final page = selectedPage ?? (card.type == 'pdfdoc' ? card.page : 0);
    final title = owner.scene.cardHeader(card);
    final quote = passage ? body.substring(detail.start, detail.end).characters.take(1800).toString() : '';
    final id = drawerHash('${card.id}/$page/${passage ? detail.start : 0}/${passage ? detail.end : 0}');
    return {
      'id': id,
      'object_id': card.id,
      'kind': passage ? 'passage' : 'card',
      'label': (page > 0 ? '$title · P$page' : title).characters.take(100).toString(),
      if (quote.isNotEmpty) 'quote': quote,
      if (page > 0 || passage)
        'anchor': StudyAnchor(
          id: 'object-${card.id}',
          objectId: card.id,
          kind: page > 0 ? 'pdf' : 'text',
          page: page,
          start: passage ? detail.start : 0,
          end: passage ? detail.start + quote.length : 0,
          quote: quote,
        ).json(),
    };
  }

  @override
  Map<String, dynamic>? get ambientFocus {
    final d = owner.document;
    final id =
        owner.reader.focusedMaterial?.id ??
        owner.edits.detail.objectId ??
        owner.edits.selection.singleOrNull ??
        _candidates.singleOrNull?.id;
    final card = d?.cards.where((c) => c.id == id && c.onCanvas && d.visible(c.layer)).firstOrNull;
    final focus = card == null ? null : _cardFocus(card, followSelection: true);
    if (ignoredFocus != null && ignoredFocus != focus?['id']) {
      ignoredFocus = null;
    }
    if (focus == null || ignoredFocus == focus['id'] || chips.any((c) => c['object_id'] == id)) {
      return null;
    }
    return focus;
  }

  void _finishMention(Map<String, dynamic> chip) {
    attach([chip], null);
    input.text = input.text.replaceFirst(RegExp(r'@[^@\n]*$'), '');
    input.selection = TextSelection.collapsed(offset: input.text.length);
    search(input.text);
  }

  Future<void> _choosePage(StudyCard card) async {
    final page = await showDialog<int>(
      context: context,
      builder: (dialog) => SimpleDialog(
        title: Text(l10n.workspacePage),
        children: [
          SizedBox(
            width: 240,
            height: 260,
            child: ListView.builder(
              itemCount: card.pageCount,
              itemBuilder: (_, i) => ListTile(
                title: Text('P${i + 1}'),
                selected: card.page == i + 1,
                onTap: () => Navigator.pop(dialog, i + 1),
              ),
            ),
          ),
        ],
      ),
    );
    if (mounted && page != null) {
      _finishMention(_cardFocus(card, selectedPage: page));
    }
  }

  @override
  Widget resourceMenu() {
    final style = Theme.of(context).textTheme.labelSmall;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: math.min(196, MediaQuery.sizeOf(context).height * .24)),
      child: Material(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(Corners.md),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(horizontal: Space.sm),
          children: [
            if (cardMatches.isNotEmpty) Text(l10n.workspaceCards, style: style),
            for (final c in cardMatches)
              ListTile(
                dense: true,
                visualDensity: VisualDensity.compact,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.dashboard_outlined, size: 16),
                title: Text(owner.scene.cardHeader(c), maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: c.type == 'pdfdoc'
                    ? TextButton(onPressed: () => _choosePage(c), child: Text('P${c.page}'))
                    : null,
                onTap: () => _finishMention(_cardFocus(c)),
              ),
            if (matches.isNotEmpty || lessonMatches.isNotEmpty) Text(l10n.workspaceMaterials, style: style),
            for (final path in matches)
              ListTile(
                dense: true,
                visualDensity: VisualDensity.compact,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.description_outlined, size: 16),
                title: Text(path, maxLines: 1, overflow: TextOverflow.ellipsis),
                onTap: () => chooseFile(path),
              ),
            for (final row in lessonMatches)
              ListTile(
                dense: true,
                leading: Icon(
                  row['kind'] == 'lesson' ? Icons.ondemand_video : Icons.picture_as_pdf_outlined,
                  size: 16,
                ),
                title: Text('${row['title']}', maxLines: 1, overflow: TextOverflow.ellipsis),
                onTap: () => _finishMention({
                  'id': studyId(),
                  'kind': row['kind'],
                  'object_id': row['lecture_id'],
                  if (row['path'] != null) 'path': row['path'],
                  'label': row['title'],
                }),
              ),
          ],
        ),
      ),
    );
  }
}
