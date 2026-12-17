part of 'study_canvas.dart';

String _recordingTitle(DateTime time) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '录音 ${time.year}-${two(time.month)}-${two(time.day)} '
      '${two(time.hour)}-${two(time.minute)}.m4a';
}

String _takeKey(String workspace, String cardId) =>
    sha256.convert(utf8.encode('$workspace/$cardId')).toString();

// A stopped take stays on this device until the card points to the saved asset.
// This also lets the user recover a take after leaving or restarting the app.
extension _CanvasAudio on StudyCanvasState {
  Future<File> _localTake(String cardId) async {
    final root = await getApplicationSupportDirectory();
    final dir = Directory(file_path.join(root.path, 'recordings'));
    await dir.create(recursive: true);
    final key = _takeKey(widget.apiWorkspace, cardId);
    return File(file_path.join(dir.path, '$key.m4a'));
  }

  Future<void> _closeMicrophone(AudioRecorder recorder) async {
    try {
      await recorder.stop();
    } finally {
      await recorder.dispose();
    }
  }

  Future<void> _startRecording() async {
    final d = document;
    if (d == null ||
        _recordingTransition ||
        _microphone != null ||
        !d.editable(d.activeLayer)) {
      return;
    }
    if (d.cards.length >= 2000) {
      _toast(l10n.studyCardLimit, kind: ToastKind.warning);
      return;
    }
    _update(() => _recordingTransition = true);
    final recorder = AudioRecorder();
    var owned = false;
    try {
      if (!await recorder.hasPermission()) {
        if (mounted) {
          _toast(l10n.studyRecordPermission, kind: ToastKind.warning);
        }
        return;
      }
      if (!mounted || document != d || !d.editable(d.activeLayer)) return;
      final id = studyId(), file = await _localTake(id);
      if (!mounted || document != d) return;
      await recorder.start(
        const RecordConfig(encoder: AudioEncoder.aacLc, numChannels: 1),
        path: file.path,
      );
      if (!mounted || document != d) return;
      final now = DateTime.now();
      final card = StudyCard(
        id: id,
        type: 'text',
        layer: d.activeLayer,
        title: _recordingTitle(now),
        generation: 'audio-recording',
        rect: Rect.fromCenter(
          center: _world(_viewport.center(Offset.zero)),
          width: 380,
          height: 112,
        ),
      );
      d.checkpoint();
      d.cards.add(card);
      _microphone = recorder;
      owned = true;
      _recordingCard = id;
      _recordingStarted = now;
      d.changed();
      await flush(commitEditor: false);
    } catch (e) {
      if (mounted) _toast(l10n.studyImportError('$e'), kind: ToastKind.error);
    } finally {
      if (!owned) await _closeMicrophone(recorder);
      if (mounted) _update(() => _recordingTransition = false);
    }
  }

  Future<void> _finishRecording() async {
    final recorder = _microphone, id = _recordingCard, d = document;
    if (recorder == null || id == null || _recordingTransition) return;
    _update(() {
      _recordingTransition = true;
      _microphone = null;
      _recordingCard = null;
    });
    try {
      await _closeMicrophone(recorder);
      if (!mounted || d == null || document != d) return;
      final card = d.cards.where((c) => c.id == id).firstOrNull;
      if (card != null) await _publishTake(d, card);
    } catch (e) {
      if (mounted) _toast(l10n.studyImportError('$e'), kind: ToastKind.error);
    } finally {
      if (mounted) _update(() => _recordingTransition = false);
    }
  }

  Future<void> _publishTake(StudyDocument d, StudyCard card) async {
    final file = await _localTake(card.id);
    if (!mounted || document != d) return;
    if (!await file.exists()) {
      if (mounted) _toast(l10n.studyRecordMissing, kind: ToastKind.warning);
      return;
    }
    if (!mounted || document != d) return;
    await _fillImport(
      d,
      card,
      _StudyImportFile(card.title, file.length, file.openRead),
      null,
      false,
    );
    if (!mounted || document != d) return;
    final saved = d.cards
        .where((c) => c.id == card.id && c.type == 'video')
        .firstOrNull;
    if (saved != null && await flush(commitEditor: false)) await file.delete();
  }

  Widget _recordingBody(StudyCard card) {
    if (_importProgress.containsKey(card.id)) return _importBody(card);
    final active = _recordingCard == card.id;
    final start = _recordingStarted;
    return Center(
      child: TextButton.icon(
        icon: Icon(active ? Icons.stop_circle_outlined : Icons.mic_outlined),
        onPressed: _recordingTransition
            ? null
            : () => active ? _finishRecording() : _publishTake(document!, card),
        label: active && start != null
            ? StreamBuilder<int>(
                stream: Stream.periodic(const Duration(seconds: 1), (i) => i),
                builder: (context, snapshot) {
                  final elapsed = DateTime.now().difference(start);
                  final seconds = elapsed.inSeconds
                      .remainder(60)
                      .toString()
                      .padLeft(2, '0');
                  return Text(
                    '${l10n.studyRecordStop}  ${elapsed.inMinutes}:$seconds',
                  );
                },
              )
            : Text(l10n.studyRecordRecover),
      ),
    );
  }
}
