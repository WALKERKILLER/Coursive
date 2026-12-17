import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:gpt_markdown/gpt_markdown.dart';
import 'package:provider/provider.dart';

import '../../core/api.dart';
import '../../core/reference_navigation.dart';
import '../../theme/prefs.dart';
import '../../theme/tokens.dart';
import '../../widgets/loading.dart';
import '../../widgets/user_avatar.dart';
import '../../core/study_reference.dart';
import '../../widgets/coursive_markdown.dart';
import '../plugins/plugin_views.dart';
import '../practice/quiz.dart';
import '../practice/quiz_models.dart';
import '../schedule/schedule_widgets.dart';
import 'assistant_controller.dart';
import 'bot_ops.dart';
import 'bot_widgets.dart';
import '../../l10n/l10n.dart';
import 'assistant_cards.dart';
import 'assistant_progress.dart';
import 'assistant_turn_actions.dart';

class AssistantUserBubble extends StatelessWidget {
  const AssistantUserBubble({super.key, required this.text});
  final String text;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bubble = Flexible(
      child: Container(
        margin: const EdgeInsets.only(
          top: Space.lg,
          bottom: Space.sm,
          left: 48,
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
        child: Text(
          text,
          style: Theme.of(context).textTheme.bodyMedium
              ?.copyWith(color: cs.onPrimaryContainer, height: 1.5),
        ),
      ),
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        bubble,
        const Padding(
          padding: EdgeInsets.only(left: Space.sm, bottom: Space.sm),
          child: UserAvatar(size: 28),
        ),
      ],
    );
  }
}

class AssistantTurn extends StatelessWidget {
  const AssistantTurn({
    super.key,
    required this.msg,
    required this.last,
    required this.onAction,
    required this.user,
  });
  final ChatMessage msg;
  final bool last;
  final ValueChanged<Map<String, dynamic>> onAction;
  final ChatMessage? user;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final prefs = context.watch<UiPrefs>();
    final children = <Widget>[];
    // Bare timestamps refer to the lecture the turn's tools worked on, else the open player.
    var ctxLecture = '';
    for (final b in msg.blocks) {
      var a = b.args;
      if (a is String) {
        a = a.startsWith('{')
            ? (() {
                try {
                  return jsonDecode(a as String);
                } catch (_) {
                  return null;
                }
              })()
            : null;
      }
      if (b.kind == 'tool' && a is Map && a['lecture_id'] != null) {
        ctxLecture = '${a['lecture_id']}';
      }
    }
    for (var i = 0; i < msg.blocks.length; i++) {
      final b = msg.blocks[i];
      final live = msg.streaming && i == msg.blocks.length - 1;
      switch (b.kind) {
        case 'thinking':
          if (prefs.showThinking && b.text.trim().isNotEmpty) {
            children.add(AssistantThinkingBlock(block: b, live: live));
          }
        case 'tool':
          children.add(AssistantToolCard(block: b));
          if (b.actions.isNotEmpty) {
            children.add(
              AssistantActions(actions: b.actions, onAction: onAction),
            );
          }
          final d = b.details;
          final op = b.appOp;
          if (op != null && !b.error) children.add(_appChip(context, b, op));
          final proposal = b.proposal;
          if (proposal != null) {
            final a = context.read<AssistantController>();
            children.add(
              ProposalCard(
                key: ValueKey(proposal['id']),
                proposal: proposal,
                onApply: () => a.applyProposal(b),
                onDismiss: () => a.dismissProposal(b),
                onUndo: () => a.undoProposal(b),
              ),
            );
          }
          final result = d?['result'] as Map?;
          if (result?['note_id'] is String && result?['card_id'] is String) {
            children.add(
              AssistantActions(
                actions: [
                  {
                    'kind': 'open_note',
                    'label': l10n.commonNotes,
                    'note_id': result!['note_id'],
                  },
                  {
                    'kind': 'open_canvas',
                    'label': l10n.studyOpenCanvas,
                    'lecture_id': result['lecture_id'],
                    'card_id': result['card_id'],
                  },
                ],
                onAction: onAction,
              ),
            );
          }
          if ((result?['item'] ?? d?['schedule']) is Map &&
              b.name == 'mark_schedule') {
            final item = (result?['item'] ?? d?['schedule']) as Map;
            children.add(
              ScheduleChatCard(
                data: item.cast<String, dynamic>(),
                duplicate: (result?['duplicate'] ?? d?['duplicate']) == true,
              ),
            );
          }
          if (b.name == 'view_slides' && d?['slides'] is List) {
            children.add(
              AssistantSlideStrip(
                lectureId: '${d!['lecture_id'] ?? ''}',
                slides: [
                  for (final x in d['slides'] as List) (x as num).toInt(),
                ],
                mode: '${d['mode'] ?? ''}',
              ),
            );
          }
          if (b.name == 'create_quiz' &&
              (result?['quiz'] ?? d?['quiz']) is Map) {
            final q = Quiz(
              ((result?['quiz'] ?? d?['quiz']) as Map).cast<String, dynamic>(),
            );
            children.add(QuizCard(key: ValueKey(q.id), quiz: q, live: true));
          }
          if (b.name == 'save_note' && (result?['note'] ?? d?['note']) is Map) {
            final note = (result?['note'] ?? d?['note']) as Map;
            children.add(
              AssistantNoteCard(
                note: note.cast<String, dynamic>(),
                onAction: onAction,
              ),
            );
          }
          if (d?['view'] is Map) {
            children.add(
              PluginView(view: (d!['view'] as Map).cast<String, dynamic>()),
            );
          }
          final timeline = result?['timeline'] ?? d?['timeline'];
          if (timeline is List && timeline.isNotEmpty) {
            children.add(
              AssistantOutlineCard(
                lectureId: '${result?['lecture_id'] ?? d?['lecture_id'] ?? ''}',
                chapters: jsonList(timeline),
                onAction: onAction,
              ),
            );
          }
        default:
          if (b.text.isNotEmpty) {
            children.add(
              CoursiveMarkdown(
                b.text,
                style: tt.bodyMedium?.copyWith(height: 1.65),
                lectureId: ctxLecture,
                onRef: (r) => r is LectureRef
                    ? onAction({
                        'kind': 'open_lecture',
                        'lecture_id': r.lectureId,
                      })
                    : openRef(
                        context,
                        r,
                        lectureId: ctxLecture,
                        onSeek: (t) => onAction({
                          'kind': 'seek',
                          'lecture_id': t.lectureId.isNotEmpty
                              ? t.lectureId
                              : ctxLecture,
                          'seconds': t.seconds,
                        }),
                      ),
                isStreaming: live,
                animation: prefs.reduceMotion
                    ? GptMarkdownAnimation.none
                    : prefs.streamAnimation,
                codeBuilder: (context, name, code, closed) =>
                    (closed ? coursiveViewBlock(context, name, code) : null) ??
                    AssistantCodeBlock(lang: name, code: code),
              ),
            );
          }
      }
    }
    if (msg.streaming && (msg.blocks.isEmpty || msg.status != null)) {
      children.add(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: Space.sm),
          child: Row(
            children: [
              const ExpressiveLoader(size: 22),
              const SizedBox(width: Space.sm),
              Flexible(
                child: Text(
                  msg.status ?? l10n.chatThinking,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (msg.error != null) {
      children.add(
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
                  msg.error!,
                  style: tt.bodySmall?.copyWith(color: cs.onErrorContainer),
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (!msg.streaming) {
      children.add(
        AssistantTurnActions(key: ObjectKey(msg), message: msg, user: user),
      );
    }

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final c in children)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.xs),
            child: c,
          ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(top: Space.sm, bottom: Space.sm),
      child: prefs.chatBubbles
          ? Container(
              padding: const EdgeInsets.fromLTRB(
                Space.lg,
                Space.md,
                Space.lg,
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
              child: content,
            )
          : content,
    );
  }
}

Widget _appChip(BuildContext context, ChatBlock b, Map<String, dynamic> op) {
  final a = context.read<AssistantController>();
  final undoable = '${op['proposal_id'] ?? ''}'.isNotEmpty;
  final icon = switch (op['op']) {
    'open' => Icons.open_in_new_rounded,
    'player' => Icons.smart_display_outlined,
    _ => Icons.check_circle_outline_rounded,
  };
  return AppOpChip(
    label: appOpLabel(op),
    icon: icon,
    done: op['undone'] == true,
    actionLabel: op['op'] == 'open' ? l10n.commonBack : l10n.commonUndo,
    doneLabel: op['op'] == 'open' ? l10n.toolReturned : l10n.commonUndone,
    onAction: op['op'] == 'open'
        ? (BotOps.canGoBackFrom(op) ? () async => BotOps.back() : null)
        : undoable
        ? () => a.undoApplied(b)
        : null,
  );
}
