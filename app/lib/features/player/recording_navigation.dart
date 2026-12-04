import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../l10n/l10n.dart';
import 'lecture_player.dart';
import 'transcript_suggestions.dart';

/// The current recording keeps its decoder when switching chapters or captions.
Future<void> navigateRecording(BuildContext context, LecturePlayer player, {bool transcriptFirst = false}) async {
  final position = await showModalBottomSheet<int>(
    context: context,
    showDragHandle: true,
    builder: (context) => _RecordingNavigation(player: player, transcriptFirst: transcriptFirst),
  );
  if (position != null && context.mounted) await player.seek(position);
}

class _RecordingNavigation extends StatefulWidget {
  const _RecordingNavigation({required this.player, required this.transcriptFirst});
  final LecturePlayer player;
  final bool transcriptFirst;
  @override
  State<_RecordingNavigation> createState() => _RecordingNavigationState();
}

class _RecordingNavigationState extends State<_RecordingNavigation> {
  Map<String, dynamic> _review = {};
  bool _showReview = true;

  @override
  Widget build(BuildContext context) {
    final player = widget.player;
    return SafeArea(child: ListenableBuilder(listenable: player, builder: (context, _) {
      final chapters = player.chapters;
      final segments = player.segments;
      return DefaultTabController(
        length: 2, initialIndex: widget.transcriptFirst || chapters.isEmpty ? 1 : 0,
        child: Column(children: [
          TabBar(tabs: [Tab(text: l10n.commonOutline), Tab(text: l10n.studyShelfTranscript)]),
          Expanded(child: TabBarView(children: [
            ListView.builder(itemCount: chapters.length, itemBuilder: (context, i) {
              final chapter = chapters[i];
              return ListTile(leading: Text(fmtClock(chapter.startMs)), title: Text(chapter.title),
                onTap: () => Navigator.pop(context, chapter.startMs));
            }),
            Column(children: [
              if (segments.isNotEmpty && player.lectureId.isNotEmpty)
                TranscriptReviewBar(lectureId: player.lectureId, call: player.api.call,
                  onChanged: (review, visible) => setState(() {
                    _review = review;
                    _showReview = visible;
                  })),
              Expanded(child: ValueListenableBuilder(valueListenable: player.position, builder: (context, at, _) {
                final active = player.segmentAt(at.inMilliseconds);
                return ListView.builder(itemCount: segments.length, itemBuilder: (context, i) {
                  final segment = segments[i];
                  final suggestions = _showReview && _review['stale'] != true
                      ? ((_review['suggestions'] as List?) ?? const []).whereType<Map>()
                          .where((s) => s['segment'] == segment.idx).map((s) => s.cast<String, dynamic>()).toList()
                      : <Map<String, dynamic>>[];
                  return ListTile(selected: i == active && at.inMilliseconds < segment.endMs,
                    leading: Text(fmtClock(segment.startMs)),
                    title: suggestions.isEmpty ? Text(segment.text) : ReviewedTranscriptText(
                      text: segment.text, query: '', style: Theme.of(context).textTheme.bodyMedium!,
                      suggestions: suggestions, onDismiss: (id) async {
                        final result = await player.api.dismissTranscriptSuggestion(player.lectureId, id);
                        if (mounted) setState(() => _review = (result as Map).cast<String, dynamic>());
                      }),
                    onTap: () => Navigator.pop(context, segment.startMs));
                });
              })),
            ]),
          ])),
        ]),
      );
    }));
  }
}
