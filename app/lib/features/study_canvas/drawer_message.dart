import '../assistant/attachment_preview.dart' show PlaceCards;
import 'study_citations.dart';
import '../assistant/shared_chat_surface.dart';

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:gpt_markdown/gpt_markdown.dart' show GptMarkdownAnimation;
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart' show AppState;
import '../../core/profile.dart' show UserProfile;
import '../../theme/tokens.dart';
import '../../widgets/coursive_markdown.dart';
import '../../widgets/loading.dart' show ExpressiveLoader;
import '../../widgets/user_avatar.dart' show UserAvatar;
import '../../l10n/l10n.dart';
import '../../theme/prefs.dart';
import '../settings/models_page.dart' show showModelPicker;

import '../practice/quiz_models.dart';
import '../practice/quiz.dart';
import 'study_document.dart';

class DrawerMessage extends StatelessWidget {
  const DrawerMessage({
    super.key,
    required this.row,
    required this.anchor,
    required this.prefs,
    required this.minAnswerHeight,
    required this.thinkingOpen,
    required this.busy,
    required this.binding,
    required this.versions,
    required this.activity,
    required this.toggleThinking,
    required this.enableVisuals,
    required this.copied,
    required this.keep,
    required this.correct,
    required this.regenerate,
    required this.cite,
    required this.undoQuiz,
    required this.renderReceipt,
    required this.place,
    required this.contains,
  });
  final ChatRow<Map> row;
  final Key anchor;
  final UiPrefs? prefs;
  final double minAnswerHeight;
  final bool thinkingOpen, busy, binding;
  final Widget? versions, activity;
  final VoidCallback toggleThinking, enableVisuals, copied, keep;
  final ValueChanged<String> correct;
  final Future<void> Function() regenerate;
  final ValueChanged<Map> cite, undoQuiz;
  final Widget Function(Map) renderReceipt;
  final PlaceCards place;
  final bool Function(String) contains;
  @override
  Widget build(BuildContext context) {
    final turn = row.value;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final question = turn['question'] as String? ?? '';
    final answer = turn['answer'] as String? ?? '';
    final state = '${turn['state'] ?? ''}';
    final pending = row.running;
    final refs = studyTurnEvidence(turn) ?? [];
    final review = studyAnswerNeedsDraft(turn);
    final archivedChips = (turn['chips'] as List? ?? [])
        .whereType<Map>()
        .toList();
    final archivedQuotes = [
      for (final c in archivedChips)
        if (chipQuoteSnippet(c, maxChars: 120).isNotEmpty)
          chipQuoteSnippet(c, maxChars: 120),
    ];
    final hasUserAvatar =
        context.watch<UserProfile?>() != null &&
        context.watch<AppState?>() != null;

    final userBubble = Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        Flexible(
          child: Container(
            margin: const EdgeInsets.only(
              top: Space.md,
              bottom: Space.sm,
              left: 40,
            ),
            padding: const EdgeInsets.symmetric(
              horizontal: Space.lg,
              vertical: Space.md,
            ),
            decoration: BoxDecoration(
              color: cs.primaryContainer,
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(Corners.xl),
                topRight: Radius.circular(Corners.xl),
                bottomLeft: Radius.circular(Corners.xl),
                bottomRight: Radius.circular(Corners.sm),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (archivedChips.isNotEmpty) ...[
                  Wrap(
                    spacing: Space.xs,
                    runSpacing: Space.xs,
                    children: [
                      for (final c in archivedChips)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: Space.sm,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: cs.surface.withValues(alpha: 0.45),
                            borderRadius: BorderRadius.circular(Corners.full),
                          ),
                          child: Text(
                            '${c['label']}',
                            style: tt.labelSmall?.copyWith(
                              color: cs.onPrimaryContainer,
                            ),
                          ),
                        ),
                    ],
                  ),
                  if (archivedQuotes.isNotEmpty) ...[
                    const SizedBox(height: Space.xs),
                    for (final q in archivedQuotes)
                      Container(
                        margin: const EdgeInsets.only(bottom: 2),
                        padding: const EdgeInsets.only(left: Space.sm),
                        decoration: BoxDecoration(
                          border: Border(
                            left: BorderSide(
                              color: cs.onPrimaryContainer.withValues(
                                alpha: 0.35,
                              ),
                              width: 2,
                            ),
                          ),
                        ),
                        child: Text(
                          '“$q”',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: tt.bodySmall?.copyWith(
                            color: cs.onPrimaryContainer.withValues(
                              alpha: 0.82,
                            ),
                            height: 1.35,
                          ),
                        ),
                      ),
                  ],
                  const SizedBox(height: Space.xs),
                ],
                Text(
                  question,
                  style: tt.bodyMedium?.copyWith(
                    color: cs.onPrimaryContainer,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (hasUserAvatar)
          const Padding(
            padding: EdgeInsets.only(left: Space.sm, bottom: Space.sm),
            child: UserAvatar(size: 28),
          ),
      ],
    );

    final turnId = '${turn['id'] ?? ''}';
    final thinking =
        '${turn['thinking'] ?? (turn['result'] is Map ? (turn['result'] as Map)['thinking'] : null) ?? ''}'
            .trim();
    final thinkingMs =
        (turn['thinking_ms'] ??
                (turn['result'] is Map
                    ? (turn['result'] as Map)['thinking_ms']
                    : null))
            as num?;
    final showThinking = thinking.isNotEmpty && (prefs?.showThinking ?? true);

    final assistantParts = <Widget>[
      ?activity,
      if (showThinking)
        Container(
          key: ValueKey('drawer-thinking-$turnId'),
          margin: const EdgeInsets.only(bottom: Space.xs),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest.withValues(alpha: 0.55),
            borderRadius: BorderRadius.circular(Corners.md),
            border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.5)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              InkWell(
                borderRadius: BorderRadius.circular(Corners.md),
                onTap: () => toggleThinking(),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: Space.sm,
                    vertical: 6,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.psychology_outlined,
                        size: 15,
                        color: cs.onSurfaceVariant,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          pending && answer.isEmpty
                              ? l10n.drawerThinking
                              : (thinkingMs != null && thinkingMs >= 500
                                    ? l10n.drawerThoughtFor(
                                        math.max(
                                          1,
                                          (thinkingMs / 1000).round(),
                                        ),
                                      )
                                    : l10n.drawerThoughtProcess),
                          style: tt.labelMedium?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                      Icon(
                        thinkingOpen
                            ? Icons.keyboard_arrow_up_rounded
                            : Icons.keyboard_arrow_down_rounded,
                        size: 16,
                        color: cs.onSurfaceVariant,
                      ),
                    ],
                  ),
                ),
              ),
              if (thinkingOpen)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    Space.sm,
                    0,
                    Space.sm,
                    Space.sm,
                  ),
                  child: Text(
                    thinking,
                    style: tt.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                      height: 1.45,
                    ),
                  ),
                ),
            ],
          ),
        ),
      if (answer.isNotEmpty)
        CoursiveMarkdown(
          studyEvidenceMarkdown(answer, refs),
          allowRemoteImages: false,
          compactHeadings: true,
          isStreaming: pending,
          animation: prefs?.streamAnimation ?? GptMarkdownAnimation.none,
          style: tt.bodyMedium?.copyWith(height: 1.6),
          evidenceBuilder: (id, _) {
            final i = refs.indexWhere((r) => r['id'] == id);
            if (i < 0) return const SizedBox.shrink();
            return InkWell(
              borderRadius: BorderRadius.circular(Corners.xs),
              onTap: () => cite(refs[i]),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                decoration: BoxDecoration(
                  color: cs.secondaryContainer,
                  borderRadius: BorderRadius.circular(Corners.xs),
                ),
                child: Text(
                  '[${i + 1}]',
                  style: tt.labelSmall?.copyWith(
                    color: cs.onSecondaryContainer,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            );
          },
        ),
      if (pending && answer.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: Space.sm),
          child: Row(
            children: [
              const ExpressiveLoader(size: 20),
              const SizedBox(width: Space.sm),
              Flexible(
                child: Text(
                  l10n.drawerBusy,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              ),
            ],
          ),
        ),
      if (pending && answer.isNotEmpty)
        Padding(
          key: const ValueKey('drawer-generating'),
          padding: const EdgeInsets.only(top: 2, bottom: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ExpressiveLoader(size: 14),
              const SizedBox(width: 6),
              Text(
                l10n.drawerGenerating,
                style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant),
              ),
            ],
          ),
        ),
      if (refs.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: Space.xs),
          child: Wrap(
            spacing: Space.xs,
            runSpacing: Space.xs,
            children: [
              for (final ref in refs)
                ActionChip(
                  visualDensity: VisualDensity.compact,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(Corners.full),
                  ),
                  side: BorderSide.none,
                  backgroundColor: cs.surfaceContainerHigh,
                  avatar: Icon(
                    Icons.my_location_rounded,
                    size: 14,
                    color: cs.onSurfaceVariant,
                  ),
                  label: Text('${ref['label'] ?? ref['id']}'),
                  onPressed: () => cite(ref),
                ),
            ],
          ),
        ),
      if (turn['result'] case {'recovery_action': {'type': final String type}})
        ActionChip(
          label: Text(
            type == 'enable_visuals'
                ? l10n.workspaceEnableRetry
                : l10n.workspaceConfigureVision,
          ),
          onPressed: busy
              ? null
              : () async {
                  if (type == 'enable_visuals') {
                    enableVisuals();
                    await regenerate();
                  } else {
                    await showModelPicker(context);
                  }
                },
        ),
      if (turn['result'] case {'quiz': final Map quiz}) ...[
        if (quiz['undone'] != true)
          QuizCard(
            quiz: Quiz({
              'id': quiz['quiz_id'],
              'title': quiz['title'],
              'count': quiz['count'],
            }),
            dense: true,
          ),
        if (quiz['undone'] != true)
          TextButton(
            onPressed: () => undoQuiz(quiz),
            child: Text(l10n.workspaceUndo),
          )
        else
          Text(l10n.commonUndone),
      ],
      if (turn['result'] case {'canvas_receipt': final Map receipt})
        renderReceipt(receipt),
      if ('${turn['error'] ?? ''}'.isNotEmpty)
        Container(
          margin: const EdgeInsets.only(top: Space.sm),
          padding: const EdgeInsets.all(Space.md),
          decoration: BoxDecoration(
            color: cs.errorContainer,
            borderRadius: BorderRadius.circular(Corners.md),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.error_outline_rounded,
                size: 18,
                color: cs.onErrorContainer,
              ),
              const SizedBox(width: Space.sm),
              Expanded(
                child: Text(
                  '${turn['error']}',
                  style: tt.bodySmall?.copyWith(color: cs.onErrorContainer),
                ),
              ),
            ],
          ),
        ),
      if (!pending && versions != null) versions!,
      if (!pending &&
          (answer.isNotEmpty || state == 'error' || state == 'cancelled'))
        Row(
          children: [
            if (answer.isNotEmpty)
              IconButton(
                visualDensity: VisualDensity.compact,
                iconSize: 16,
                tooltip: l10n.commonCopy,
                onPressed: () {
                  Clipboard.setData(
                    ClipboardData(text: studyPlainAnswer(answer)),
                  );
                  copied();
                },
                icon: const Icon(Icons.copy_rounded),
              ),
            if (answer.isNotEmpty &&
                state == 'done' &&
                turn['result']?['canvas_receipt'] == null &&
                turn['result']?['quiz'] == null)
              IconButton(
                visualDensity: VisualDensity.compact,
                iconSize: 18,
                tooltip: review ? l10n.drawerReview : l10n.drawerPaste,
                onPressed: () => keep(),
                icon: Icon(
                  review ? Icons.preview_outlined : Icons.note_add_outlined,
                ),
              ),
            if (question.isNotEmpty)
              IconButton(
                key: ValueKey('drawer-regenerate-$turnId'),
                visualDensity: VisualDensity.compact,
                iconSize: 17,
                tooltip: state == 'error'
                    ? l10n.drawerRetry
                    : l10n.drawerRegenerate,
                onPressed: (busy || binding) ? null : () => regenerate(),
                icon: const Icon(Icons.refresh_rounded),
              ),
            if (answer.isNotEmpty && state == 'done')
              PopupMenuButton<String>(
                tooltip: l10n.drawerCorrection,
                padding: EdgeInsets.zero,
                icon: const Icon(Icons.bookmark_add_outlined, size: 17),
                onSelected: correct,
                itemBuilder: (_) => [
                  for (final pair in [
                    ('canvas', l10n.drawerCanvas),
                    ('course', l10n.drawerCourse),
                  ])
                    PopupMenuItem(
                      value: pair.$1,
                      child: Text('${l10n.drawerCorrection} · ${pair.$2}'),
                    ),
                ],
              ),
          ],
        ),
    ];

    final assistantContent = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final part in assistantParts)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.xs),
            child: part,
          ),
      ],
    );

    return Padding(
      key: ValueKey('drawer-turn-$turnId'),
      padding: const EdgeInsets.only(bottom: Space.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          KeyedSubtree(key: anchor, child: userBubble),
          if (turn['files'] is List)
            row.attachments(place: place, contains: contains),
          ConstrainedBox(
            constraints: BoxConstraints(minHeight: minAnswerHeight),
            child: Align(
              alignment: Alignment.topLeft,
              child: assistantParts.isEmpty
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.only(
                        top: Space.xs,
                        bottom: Space.sm,
                      ),
                      child: prefs?.chatBubbles == true
                          ? Container(
                              padding: const EdgeInsets.fromLTRB(
                                Space.md,
                                Space.md,
                                Space.md,
                                Space.xs,
                              ),
                              decoration: BoxDecoration(
                                color: cs.surfaceContainer,
                                borderRadius: const BorderRadius.only(
                                  topLeft: Radius.circular(Corners.sm),
                                  topRight: Radius.circular(Corners.xl),
                                  bottomLeft: Radius.circular(Corners.xl),
                                  bottomRight: Radius.circular(Corners.xl),
                                ),
                              ),
                              child: assistantContent,
                            )
                          : assistantContent,
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

String chipQuoteSnippet(Map chip, {int maxChars = 36}) {
  final anchor = chip['anchor'];
  final raw = (chip['quote'] ?? (anchor is Map ? anchor['quote'] : null) ?? '')
      .toString()
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (raw.isEmpty) return '';
  final chars = raw.characters;
  if (chars.length <= maxChars) return raw;
  return '${chars.take(maxChars)}…';
}
