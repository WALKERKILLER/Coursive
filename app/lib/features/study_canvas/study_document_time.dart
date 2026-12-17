part of 'study_canvas.dart';

enum _RememberTime { once, timestamp, card }

extension _StudyDocumentTime on StudyCanvasState {
  DocumentLectureLinks get _lectureLinks {
    final d = document!;
    if (_documentLinks == null || _linkDocument != d || _linkEdit != d.edit) {
      _linkDocument = d;
      _linkEdit = d.edit;
      _documentLinks = DocumentLectureLinks(
        d,
        widget._player?.lectureId ?? '',
        verified: _receiptLectures,
      );
    }
    return _documentLinks!;
  }

  // Desk cards store workspace-scoped receipts, not the original lecture ID.
  // Keep the validated identity in memory and never copy it into the document.
  Future<void> _readTimeSources(
    StudyCard card,
    TimeRef ref, {
    bool retry = false,
  }) async {
    if (ref.lectureId.isNotEmpty) return;
    final doc = document;
    for (final a in card.sources) {
      if (!DocumentLectureLinks.receipt(a) ||
          !DocumentLectureLinks.covers(a, ref.startMs ?? ref.seconds * 1000)) {
        continue;
      }
      final key = DocumentLectureLinks.receiptKey(a);
      final cached = _receiptLectures[key];
      if (cached != null && (cached.isNotEmpty || !retry)) continue;
      await _receiptReads.putIfAbsent(key, () async {
        var id = '';
        try {
          final receipt = await _deskSourceReceipt(a);
          final anchor = StudyAnchor.fromJson(receipt['anchor'] as Map);
          if (receipt['kind'] == 'read_transcript' &&
              anchor.fingerprint == a.fingerprint &&
              anchor.timeStartMs == a.timeStartMs &&
              anchor.timeEndMs == a.timeEndMs) {
            id = receipt['lecture_id'] as String? ?? '';
          }
        } catch (_) {
          // Missing proof leaves the other lecture associations available.
        }
        if (!mounted || document != doc || _receiptLectures[key] == id) return;
        _update(() {
          _receiptLectures[key] = id;
          _documentLinks = null;
        });
      });
      _receiptReads.remove(key);
    }
  }

  void _publishPosition(String id, int ms) {
    if (id.isEmpty || ms < 0) return;
    _lecturePosition.value = (lectureId: id, seconds: ms ~/ 1000);
    _hasLecturePosition.value = true;
  }

  void _lessonPosition() {
    final player = widget._player;
    if (player != null) {
      _publishPosition(player.lectureId, player.position.value.inMilliseconds);
    }
  }

  Future<void> _openDocumentTime(
    StudyCard card,
    MarkdownTime stamp,
    int offset,
    int block,
  ) async {
    final d = document!;
    if (card.sources.any(DocumentLectureLinks.receipt)) {
      await _readTimeSources(card, stamp.ref, retry: true);
      if (!mounted || document != d || !d.cards.contains(card)) return;
    }
    final match = _lectureLinks.resolve(
      card,
      stamp.ref,
      block < 0 ? offset : null,
    );
    var id = match.lectureId;
    if (id == null) {
      final body = block < 0 ? card.text : card.blocks[block].text;
      final choice = await _pickRecording(
        card,
        match,
        offset >= 0 &&
            offset <= body.length &&
            body.startsWith(stamp.raw, offset),
      );
      if (choice == null ||
          !mounted ||
          document != d ||
          !d.cards.contains(card)) {
        return;
      }
      id = choice.$1;
      if (choice.$2 != _RememberTime.once) {
        if (!d.editable(card.layer)) {
          _toast(l10n.studyLocked, kind: ToastKind.warning);
          return;
        }
        if (choice.$2 == _RememberTime.card) {
          if (!_bindDocumentLecture(d, card, id)) return;
        } else {
          final next = body.replaceRange(
            offset,
            offset + stamp.raw.length,
            '[${stamp.label}](${lectureTimeUri(id, stamp.ref.seconds, stamp.ref.endMs)})',
          );
          if (block >= 0 &&
              block < card.blocks.length &&
              card.blocks[block].text == body) {
            d.checkpoint();
            card.blocks[block].text = next;
            d.changed();
          } else if (block < 0 && card.text == body) {
            // Reuse the note editor's revision checks and annotation rebasing.
            await _text(card);
            if (!mounted || _textCard != card || _textBase != body) {
              if (mounted) {
                _toast(l10n.studyEvidenceStale, kind: ToastKind.warning);
              }
              return;
            }
            _textInput.text = next;
            if (!await _saveText() || !mounted) return;
          } else {
            _toast(l10n.studyEvidenceStale, kind: ToastKind.warning);
            return;
          }
        }
      }
    }
    await _playDocumentTime(id, stamp.ref.startMs ?? stamp.ref.seconds * 1000);
  }

  bool _bindDocumentLecture(StudyDocument d, StudyCard card, String lecture) {
    if (!widget.standalone) {
      d.checkpoint();
      card.sourceLectureId = lecture;
      d.changed();
      return true;
    }

    final links = _lectureLinks;
    final targets = links.recordings[lecture];
    if (targets == null) {
      _toast(l10n.studySelectionChanged, kind: ToastKind.warning);
      return false;
    }
    final conflicts = <StudyConnection>{};
    var alreadyLinked = false;
    for (final edge in d.connections) {
      if (edge.from != card.id && edge.to != card.id) continue;
      final peer = links.cards[edge.from == card.id ? edge.to : edge.from];
      if (peer == null) continue;
      final id = links.recordingId(peer);
      if (id == lecture) {
        alreadyLinked = true;
      } else if (id.isNotEmpty) {
        if (!d.editable(peer.layer)) {
          _toast(l10n.studyLocked, kind: ToastKind.warning);
          return false;
        }
        conflicts.add(edge);
      }
    }
    final target = targets.where((c) => d.editable(c.layer)).firstOrNull;
    if (!alreadyLinked && target == null) {
      _toast(l10n.studyLocked, kind: ToastKind.warning);
      return false;
    }
    if (!alreadyLinked && d.connections.length - conflicts.length >= 4000) {
      _toast(l10n.studyConnectionLimit, kind: ToastKind.warning);
      return false;
    }
    if (alreadyLinked && conflicts.isEmpty) return true;
    d.checkpoint();
    d.connections.removeWhere(conflicts.contains);
    if (!alreadyLinked) {
      d.connections.add(StudyConnection(studyId(), card.id, target!.id, ''));
    }
    d.changed();
    return true;
  }

  Future<(String, _RememberTime)?> _pickRecording(
    StudyCard card,
    LectureMatch match,
    bool canRewrite,
  ) {
    var remember = _RememberTime.once;
    final recordings = _lectureLinks.recordings;
    final ids = match.candidates.isEmpty ? recordings.keys : match.candidates;
    final options = {
      for (final id in ids)
        id: recordings[id] == null ? id : _cardHeader(recordings[id]!.first),
    };
    bool hasBindingTarget(String id) =>
        !widget.standalone || recordings.containsKey(id);
    final canBind = !widget.standalone || options.keys.any(hasBindingTarget);
    return showDialog<(String, _RememberTime)>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (_, update) => SimpleDialog(
          title: Text(l10n.handoutChooseRecording),
          children: [
            if (document!.editable(card.layer))
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: DropdownButton<_RememberTime>(
                  isExpanded: true,
                  value: remember,
                  items: [
                    DropdownMenuItem(
                      value: _RememberTime.once,
                      child: Text(l10n.handoutJumpOnce),
                    ),
                    if (canRewrite)
                      DropdownMenuItem(
                        value: _RememberTime.timestamp,
                        child: Text(l10n.handoutBindTimestamp),
                      ),
                    if (canBind)
                      DropdownMenuItem(
                        value: _RememberTime.card,
                        child: Text(l10n.handoutBindCard),
                      ),
                  ],
                  onChanged: (v) {
                    if (v != null) update(() => remember = v);
                  },
                ),
              ),
            for (final entry in options.entries)
              if (remember != _RememberTime.card || hasBindingTarget(entry.key))
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(dialog, (entry.key, remember)),
                  child: Text(entry.value.isEmpty ? entry.key : entry.value),
                ),
            if (options.isEmpty) ...[
              for (final course
                  in context.read<AppState?>()?.courses ?? <Course>[])
                _CourseRecordingChoices(
                  api: widget.api,
                  course: course,
                  choose: (id) => Navigator.pop(dialog, (id, remember)),
                ),
              if (context.read<AppState?>()?.courses.isNotEmpty != true)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(l10n.recordingUnavailable),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _playDocumentTime(String id, int ms) async {
    if (_showCanvasRecording(id, ms, play: true)) return;
    await _openDeskTime(id, ms);
  }

  void _focusDocumentTarget(StudyCard card) {
    _focusedMarkdown.saveVisiblePosition();
    _update(() {
      _focusedMaterial = _returnToMaterial = null;
      if (card.collapsed && document!.editable(card.layer)) {
        _setCardCollapsed(card, false);
        document!.changed();
      }
    });
    _centerCard(card);
  }

  Future<void> _locateDocument(List<StudyCard> cards) async {
    final card = cards.length == 1
        ? cards.single
        : await showDialog<StudyCard>(
            context: context,
            builder: (dialog) => SimpleDialog(
              title: Text(l10n.handoutRelated),
              children: [
                for (final c in cards)
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(dialog, c),
                    child: Text(_cardHeader(c)),
                  ),
              ],
            ),
          );
    if (mounted &&
        card != null &&
        document!.cards.contains(card) &&
        document!.visible(card.layer)) {
      _focusDocumentTarget(card);
    }
  }

  void _insertLectureTime(StudyCard card) {
    final p = _lecturePosition.value;
    if (p == null || _textSaving) return;
    final label = fmtClock(p.seconds * 1000);
    final id = _lectureLinks.resolve(card, TimeRef('', p.seconds)).lectureId;
    final text = id == p.lectureId
        ? '[$label] '
        : '[$label](${lectureTimeUri(p.lectureId, p.seconds)}) ';
    final value = _textInput.value;
    final range = value.selection.isValid
        ? value.selection
        : TextSelection.collapsed(offset: value.text.length);
    _textInput.value = TextEditingValue(
      text: value.text.replaceRange(range.start, range.end, text),
      selection: TextSelection.collapsed(offset: range.start + text.length),
    );
    _textFocus.requestFocus();
  }
}

class _CourseRecordingChoices extends StatefulWidget {
  const _CourseRecordingChoices({
    required this.api,
    required this.course,
    required this.choose,
  });
  final Api api;
  final Course course;
  final ValueChanged<String> choose;
  @override
  State<_CourseRecordingChoices> createState() =>
      _CourseRecordingChoicesState();
}

class _CourseRecordingChoicesState extends State<_CourseRecordingChoices> {
  Future<dynamic>? lectures;
  @override
  Widget build(BuildContext context) => ExpansionTile(
    title: Text(widget.course.title),
    onExpansionChanged: (open) {
      if (open && lectures == null) {
        final request = widget.api.get(
          '/api/courses/${Uri.encodeComponent(widget.course.id)}/lectures',
        );
        setState(() {
          lectures = request;
        });
      }
    },
    children: [
      FutureBuilder(
        future: lectures,
        builder: (_, snapshot) {
          if (snapshot.hasError) return Text(l10n.studyVideoUnavailable);
          if (!snapshot.hasData) return const LinearProgressIndicator();
          final rows = jsonList((snapshot.data as Map)['lectures'])
              .whereType<Map>()
              .map((m) => Lecture(m.cast()))
              .where((l) => l.hasStudyMaterial);
          return Column(
            children: [
              if (rows.isEmpty) Text(l10n.recordingUnavailable),
              for (final l in rows)
                ListTile(
                  title: Text(l.title),
                  onTap: () => widget.choose(l.id),
                ),
            ],
          );
        },
      ),
    ],
  );
}
