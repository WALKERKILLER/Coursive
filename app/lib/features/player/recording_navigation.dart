import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../l10n/l10n.dart';
import 'lecture_player.dart';

/// Jump within the current recording without replacing its canvas or decoder.
Future<void> navigateRecording(
  BuildContext context,
  LecturePlayer player,
) async {
  final transcripts = player.segments;
  final chapters = player.chapters;
  if (transcripts.isEmpty && chapters.isEmpty) return;
  final sections = [
    if (chapters.isNotEmpty)
      (
        label: l10n.commonOutline,
        count: chapters.length,
        item: (int i) => (chapters[i].startMs, chapters[i].title),
      ),
    if (transcripts.isNotEmpty)
      (
        label: l10n.studyShelfTranscript,
        count: transcripts.length,
        item: (int i) => (transcripts[i].startMs, transcripts[i].text),
      ),
  ];
  final position = await showModalBottomSheet<int>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: DefaultTabController(
        length: sections.length,
        child: Column(
          children: [
            TabBar(
              tabs: [for (final section in sections) Tab(text: section.label)],
            ),
            Expanded(
              child: TabBarView(
                children: [
                  for (final section in sections)
                    ListView.builder(
                      itemCount: section.count,
                      itemBuilder: (context, i) {
                        final (at, text) = section.item(i);
                        return ListTile(
                          leading: Text(fmtClock(at)),
                          title: Text(text),
                          onTap: () => Navigator.pop(context, at),
                        );
                      },
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
  if (position != null && context.mounted) await player.seek(position);
}
