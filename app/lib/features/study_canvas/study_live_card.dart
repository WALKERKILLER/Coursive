import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/plugin_navigation.dart';
import '../../core/plugins.dart';
import '../../l10n/l10n.dart';
import '../../core/ui_slots.dart';
import '../plugins/plugin_contributions.dart';
import '../plugins/plugin_web_page.dart';
import 'study_document.dart';

class StudyLiveCard extends StatelessWidget {
  const StudyLiveCard({
    super.key,
    required this.card,
    required this.canvas,
    required this.locate,
    required this.stateChanged,
  });
  final StudyCard card;
  final String canvas;
  final ValueChanged<StudyAnchor> locate;
  final ValueChanged<Map<String, dynamic>> stateChanged;

  @override
  Widget build(BuildContext context) {
    final data = card.widget ?? {},
        plugin = data['plugin_id'],
        state = (data['state'] as Map?) ?? {};
    final fallback = data['fallback'] as Map? ?? {};
    final store = context.watch<PluginStore?>();
    final active = store?.active.where((p) => p['id'] == plugin).firstOrNull;
    final pages = (active?['contributes']?['pages'] as List?) ?? [];
    final view = pages
        .whereType<Map>()
        .where((p) => p['id'] == state['view_id'])
        .firstOrNull;
    Widget body = Text('${fallback['summary'] ?? card.text}');
    if (active != null &&
        data['object_type'] == 'flashcard' &&
        state['question'] is String &&
        state['answer'] is String) {
      final revealed = state['revealed'] == true;
      body = SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(state['question'] as String),
            if (revealed) Text(state['answer'] as String),
            TextButton(
              onPressed: () => stateChanged({'revealed': !revealed}),
              child: Text(
                revealed ? l10n.canvasHideAnswer : l10n.canvasShowAnswer,
              ),
            ),
          ],
        ),
      );
    }
    if (active != null && view != null) {
      final page = PluginPageContribution.fromEntry(
        PluginEntry(active, 'pages', view),
      );
      if (page.renderer == 'web-ui') {
        body = PluginWebPage(
          key: ValueKey('${card.id}-${page.key}'),
          page: page,
        );
      } else if (page.renderer == 'declarative' &&
          page.view['document'] is Map) {
        body = SingleChildScrollView(
          child: PluginDeclarativeView(
            pluginId: page.pluginId,
            viewId: page.id,
            document: Map<String, dynamic>.from(page.view['document']),
            hostContext: {
              'canvas_id': canvas,
              'card_id': card.id,
              'state': state,
            },
            initialState: Map<String, dynamic>.from(state),
            onStatePatch: stateChanged,
          ),
        );
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Padding(padding: const EdgeInsets.all(8), child: body),
        ),
        if (active != null)
          UiSlotOutlet(
            target: 'canvas.live_cards',
            context_: {'canvas_id': canvas, 'card_id': card.id},
            scope: canvas,
          ),
        if (card.sources.isNotEmpty)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final source in card.sources)
                  ActionChip(
                    avatar: const Icon(Icons.link, size: 14),
                    label: Text(
                      source.quote.isNotEmpty
                          ? source.quote.characters.take(30).toString()
                          : source.id,
                    ),
                    onPressed: () => locate(source),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
