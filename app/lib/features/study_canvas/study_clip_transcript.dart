part of 'study_canvas.dart';

/// A clip belongs to one canvas. Abandoning its reader cancels running work.
Future<Map> _readCanvasClip(Api api, String canvas, Map request, void Function() check) async {
  final task = await api.prepareCanvasMedia(canvas, request);
  final id = task['id'] as String;
  final deadline = DateTime.now().add(const Duration(seconds: 150));
  var running = true;
  try {
    while (true) {
      check();
      final status = await api.canvasMediaTask(canvas, id);
      running = status['state'] == 'running';
      check();
      if (status['state'] == 'done') return status['result'] as Map;
      if (!running) throw FormatException(status['message'] as String? ?? l10n.studyVideoUnavailable);
      if (DateTime.now().isAfter(deadline)) throw FormatException(l10n.studyVideoUnavailable);
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
  } finally {
    if (running) {
      try {
        await api.cancelCanvasMedia(canvas, id).timeout(const Duration(seconds: 5));
      } on Exception {
        // The daemon also expires the task. Preserve the original failure.
      }
    }
  }
}

extension _StudyClipTranscription on StudyCanvasState {
  Future<void> _transcribeClip(StudyDocument doc, StudyCard card) async {
    final player = _recordingPlayer(card);
    final from = _recordingPosition(card);
    final duration = player?.duration.inMilliseconds ?? 0;
    final to = duration > 0 ? math.min(duration, from + 30000) : from + 30000;
    if (from >= to) {
      _toast(l10n.studyClipNoSpeech);
      return;
    }
    if (!await flush() ||
        !mounted ||
        document != doc ||
        _reader.current != card.id ||
        !doc.cards.contains(card)) {
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (_) => _ClipTranscriptDialog(
        api: widget.api,
        canvas: widget.host.id,
        card: card.id,
        from: from,
        to: to,
      ),
    );
  }
}

class _ClipTranscriptDialog extends StatefulWidget {
  const _ClipTranscriptDialog({
    required this.api,
    required this.canvas,
    required this.card,
    required this.from,
    required this.to,
  });
  final Api api;
  final String canvas, card;
  final int from, to;

  @override
  State<_ClipTranscriptDialog> createState() => _ClipTranscriptDialogState();
}

class _ClipTranscriptDialogState extends State<_ClipTranscriptDialog> {
  late final result = _read();

  Future<String> _read() async {
    final clip = await _readCanvasClip(widget.api, widget.canvas, {
      'object_id': widget.card,
      'from_ms': widget.from,
      'to_ms': widget.to,
      'transcribe': true,
      'frame': false,
    }, () {
      if (!mounted) throw FormatException(l10n.studySelectionChanged);
    });
    final text = (clip['text'] as String? ?? '').trim();
    return text.isEmpty ? l10n.studyClipNoSpeech : text;
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(l10n.studyTranscribeClip),
    content: FutureBuilder<String>(
      future: result,
      builder: (_, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const LinearProgressIndicator();
        }
        return SingleChildScrollView(
          child: SelectableText(snapshot.error?.toString() ?? snapshot.data!),
        );
      },
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(l10n.commonClose),
      ),
    ],
  );
}
