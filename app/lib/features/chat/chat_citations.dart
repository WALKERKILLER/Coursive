import '../study_canvas/study_source_navigation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:gpt_markdown/gpt_markdown.dart';

import '../../core/reference_navigation.dart';
import '../../core/study_reference.dart';
import '../../theme/prefs.dart';
import '../../theme/tokens.dart';
import '../../widgets/coursive_markdown.dart';
import '../../l10n/l10n.dart';
import '../plugins/plugin_views.dart';
import '../study_canvas/study_citations.dart';
import '../study_canvas/study_evidence.dart';
import '../study_canvas/study_document.dart';
import '../study_canvas/study_conversation_widgets.dart';
import 'chat_session_adapter.dart';
import 'chat_cards.dart';

/// Keep verified references out of model-supplied links. A tool action can
/// only be dispatched by a session which owns the corresponding command.
class ChatCitations extends StatelessWidget {
  const ChatCitations({
    super.key,
    required this.model,
    required this.text,
    required this.lecture,
    required this.live,
  });
  final ChatMessageModel model;
  final String text, lecture;
  final bool live;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final prefs = context.watch<UiPrefs?>();
    final onAction = model.onAction;
    final turn = model.turn;
    final links = model.links;
    final owner = links?.owner;
    final refs = model.evidence;
    final conversation = links?.pinConversation;
    final result = turn?['result'] as Map?;
    final sources = refs == null ? (result?['sources'] as List? ?? const []).whereType<Map>() : const <Map>[];
    final pin = turn != null && turn['state'] == 'done' && owner != null && conversation != null
        ? CanvasPinButton(
            key: ValueKey('study-pin-answer-${model.id}'),
            pinned: owner.drawer.pinnedCard(turn, conversation, links!.history),
            onPin: () => owner.drawer.pinAnswer(turn, conversation),
            onShow: owner.drawer.revealCard,
          )
        : null;
    final cite = links?.cite;
    final body = CoursiveMarkdown(
      refs == null ? text : studyEvidenceMarkdown(text, refs),
      allowRemoteImages: turn == null,
      isStreaming: live,
      style: Theme.of(context).textTheme.bodyMedium?.copyWith(height: 1.65),
      compactHeadings: turn != null,
      lectureId: lecture,
      animation: prefs == null || prefs.reduceMotion ? GptMarkdownAnimation.none : prefs.streamAnimation,
      codeBuilder: (context, name, code, closed) =>
          (closed && onAction != null ? coursiveViewBlock(context, name, code) : null) ??
          AssistantCodeBlock(lang: name, code: code),
      verifiedLinks: {
        if (refs != null && owner != null)
          for (final ref in refs)
            if (ref['teaching_ref'] case final String url)
              url: () => cite == null ? owner.evidence.followEvidence(ref) : cite(ref),
      },
      evidenceBuilder: refs == null
          ? null
          : (id, _) {
              final i = refs.indexWhere((e) => '${e['id']}' == id);
              if (i < 0 || owner == null) return const SizedBox.shrink();
              if (cite == null) return CanvasCitationMark(owner: owner, evidence: refs[i], number: i + 1);
              return InkWell(
                onTap: () => cite(refs[i]),
                child: Text('[${i + 1}]', style: TextStyle(color: cs.primary)),
              );
            },
      onRef: onAction == null
          ? null
          : (r) => r is LectureRef
                ? onAction({'kind': 'open_lecture', 'lecture_id': r.lectureId})
                : openRef(
                    context,
                    r,
                    lectureId: lecture,
                    onSeek: (t) => onAction({
                      'kind': 'seek',
                      'lecture_id': t.lectureId.isEmpty ? lecture : t.lectureId,
                      'seconds': t.seconds,
                    }),
                  ),
    );
    if (owner == null) return body;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        body,
        if (refs != null && links?.onFollowup != null && turn?['state'] == 'done')
          Padding(
            padding: const EdgeInsets.only(top: Space.sm),
            child: CanvasProvenance(
              owner: owner,
              evidence: refs,
              suggestions: result?['suggestions'] as List? ?? const [],
              trailing: pin,
              onFollowup: links!.onFollowup!,
            ),
          )
        else if (pin != null)
          Align(alignment: AlignmentDirectional.centerEnd, child: pin),
        if (cite != null && refs != null || sources.isNotEmpty)
          Wrap(
            spacing: Space.xs,
            runSpacing: Space.xs,
            children: [
              for (final ref in refs ?? sources)
                MouseRegion(
                  onEnter: (_) => links?.onHover?.call('${ref['object_id'] ?? ''}'),
                  onExit: (_) => links?.onHover?.call(null),
                  child: ActionChip(
                    visualDensity: VisualDensity.compact,
                    backgroundColor: links?.focusSource != null && links?.focusSource == ref['object_id']
                        ? cs.secondaryContainer
                        : null,
                    avatar: const Icon(Icons.my_location_rounded, size: 16),
                    label: Text(
                      '${ref['label'] ?? ref['id'] ?? l10n.studySourceShow}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onPressed: () => cite != null && refs != null
                        ? cite(ref)
                        : owner.evidence.focusSource(StudyAnchor.fromJson(ref)),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}
