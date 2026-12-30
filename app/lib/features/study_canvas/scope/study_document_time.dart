import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/material.dart';
import 'package:path/path.dart' as file_path;
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:record/record.dart';

import '../../../core/api.dart';
import '../../../core/app_state.dart' show AppState;
import '../../../core/format.dart';
import '../../../core/markdown_time.dart';
import '../../../core/models.dart' hide Source;
import '../../../core/study_reference.dart';
import '../../../l10n/l10n.dart';
import '../../../widgets/states.dart';
import '../../../widgets/timestamp_links.dart';
import '../../player/lecture_player.dart';
import '../model/study_context.dart';
import '../model/study_document.dart';
import '../readers/study_canvas_local_video.dart';
import 'canvas_config.dart';
import 'canvas_ports.dart';

class MediaController extends MediaBase with CanvasAudio, StudyClipTranscription {
  MediaController(super.canvasScope);
  @override
  AudioRecorder? microphone;
  @override
  String? recordingCard;
  @override
  bool recordingTransition = false;
  @override
  DateTime? recordingStarted;
  @override
  String? activeLocalVideo;
  @override
  final videoRates = <String, double>{};
  @override
  final localVideoKeys = <String, GlobalKey<CanvasLocalVideoState>>{};
  @override
  final recordings = <(String, String), Future<LinkedRecording?>>{};
  @override
  final hasLecturePosition = ValueNotifier(false);
  @override
  final lecturePosition = ValueNotifier<LecturePosition?>(null);
  @override
  final receiptLectures = <String, String>{};
  @override
  final receiptReads = <String, Future<void>>{};
  @override
  DocumentLectureLinks? documentLinks;
  StudyDocument? _linkDocument;
  int? _linkEdit;
  @override
  final localVideoTimes = <String, int>{};

  @override
  DocumentLectureLinks get lectureLinks {
    final d = document!;
    if (documentLinks == null || _linkDocument != d || _linkEdit != d.edit) {
      _linkDocument = d;
      _linkEdit = d.edit;
      documentLinks = DocumentLectureLinks(d, widget.player?.lectureId ?? '', verified: receiptLectures);
    }
    return documentLinks!;
  }

  // Desk cards store workspace-scoped receipts, not the original lecture ID.
  // Keep the validated identity in memory and never copy it into the document.
  @override
  Future<void> readTimeSources(StudyCard card, TimeRef ref, {bool retry = false}) async {
    if (ref.lectureId.isNotEmpty) return;
    final doc = document;
    for (final a in card.sources) {
      if (!DocumentLectureLinks.receipt(a) || !DocumentLectureLinks.covers(a, ref.startMs ?? ref.seconds * 1000)) {
        continue;
      }
      final key = DocumentLectureLinks.receiptKey(a);
      final cached = receiptLectures[key];
      if (cached != null && (cached.isNotEmpty || !retry)) continue;
      await receiptReads.putIfAbsent(key, () async {
        var id = '';
        try {
          final receipt = await canvasScope.desk.deskSourceReceipt(a);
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
        if (!mounted || document != doc || receiptLectures[key] == id) return;
        update(() {
          receiptLectures[key] = id;
          documentLinks = null;
        });
      });
      receiptReads.remove(key);
    }
  }

  @override
  void publishPosition(String id, int ms) {
    if (id.isEmpty || ms < 0) return;
    lecturePosition.value = (lectureId: id, seconds: ms ~/ 1000);
    hasLecturePosition.value = true;
  }

  @override
  void lessonPosition() {
    final player = widget.player;
    if (player != null) {
      publishPosition(player.lectureId, player.position.value.inMilliseconds);
    }
  }

  @override
  Future<void> openDocumentTime(StudyCard card, MarkdownTime stamp, int offset, int block) async {
    final d = document!;
    if (card.sources.any(DocumentLectureLinks.receipt)) {
      await readTimeSources(card, stamp.ref, retry: true);
      if (!mounted || document != d || !d.cards.contains(card)) return;
    }
    final match = lectureLinks.resolve(card, stamp.ref, block < 0 ? offset : null);
    var id = match.lectureId;
    if (id == null) {
      final body = block < 0 ? card.text : card.blocks[block].text;
      final choice = await _pickRecording(
        card,
        match,
        offset >= 0 && offset <= body.length && body.startsWith(stamp.raw, offset),
      );
      if (choice == null || !mounted || document != d || !d.cards.contains(card)) {
        return;
      }
      id = choice.$1;
      if (choice.$2 != _RememberTime.once) {
        if (!d.editable(card.layer)) {
          toast(l10n.studyLocked, kind: ToastKind.warning);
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
          if (block >= 0 && block < card.blocks.length && card.blocks[block].text == body) {
            d.checkpoint();
            card.blocks[block].text = next;
            d.changed();
          } else if (block < 0 && card.text == body) {
            // Reuse the note editor's revision checks and annotation rebasing.
            await canvasScope.edits.text(card);
            if (!mounted || canvasScope.edits.textCard != card || canvasScope.edits.textBase != body) {
              if (mounted) {
                toast(l10n.studyEvidenceStale, kind: ToastKind.warning);
              }
              return;
            }
            canvasScope.edits.textInput.text = next;
            if (!await canvasScope.edits.saveText() || !mounted) return;
          } else {
            toast(l10n.studyEvidenceStale, kind: ToastKind.warning);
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

    final links = lectureLinks;
    final targets = links.recordings[lecture];
    if (targets == null) {
      toast(l10n.studySelectionChanged, kind: ToastKind.warning);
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
          toast(l10n.studyLocked, kind: ToastKind.warning);
          return false;
        }
        conflicts.add(edge);
      }
    }
    final target = targets.where((c) => d.editable(c.layer)).firstOrNull;
    if (!alreadyLinked && target == null) {
      toast(l10n.studyLocked, kind: ToastKind.warning);
      return false;
    }
    if (!alreadyLinked && d.connections.length - conflicts.length >= 4000) {
      toast(l10n.studyConnectionLimit, kind: ToastKind.warning);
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

  Future<(String, _RememberTime)?> _pickRecording(StudyCard card, LectureMatch match, bool canRewrite) {
    var remember = _RememberTime.once;
    final recordings = lectureLinks.recordings;
    final ids = match.candidates.isEmpty ? recordings.keys : match.candidates;
    final options = {
      for (final id in ids) id: recordings[id] == null ? id : canvasScope.scene.cardHeader(recordings[id]!.first),
    };
    bool hasBindingTarget(String id) => !widget.standalone || recordings.containsKey(id);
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
                    DropdownMenuItem(value: _RememberTime.once, child: Text(l10n.handoutJumpOnce)),
                    if (canRewrite)
                      DropdownMenuItem(value: _RememberTime.timestamp, child: Text(l10n.handoutBindTimestamp)),
                    if (canBind) DropdownMenuItem(value: _RememberTime.card, child: Text(l10n.handoutBindCard)),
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
              for (final course in context.read<AppState?>()?.courses ?? <Course>[])
                _CourseRecordingChoices(
                  api: widget.api,
                  course: course,
                  choose: (id) => Navigator.pop(dialog, (id, remember)),
                ),
              if (context.read<AppState?>()?.courses.isNotEmpty != true)
                Padding(padding: const EdgeInsets.all(24), child: Text(l10n.recordingUnavailable)),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _playDocumentTime(String id, int ms) async {
    if (canvasScope.evidence.showCanvasRecording(id, ms, play: true)) return;
    await canvasScope.desk.openDeskTime(id, ms);
  }

  @override
  void focusDocumentTarget(StudyCard card) {
    canvasScope.reader.focusedMarkdown.saveVisiblePosition();
    update(() {
      canvasScope.reader.focusedMaterial = canvasScope.reader.returnToMaterial = null;
      if (card.collapsed && document!.editable(card.layer)) {
        canvasScope.scene.setCardCollapsed(card, false);
        document!.changed();
      }
    });
    canvasScope.viewport.centerCard(card);
  }

  @override
  Future<void> locateDocument(List<StudyCard> cards) async {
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
                    child: Text(canvasScope.scene.cardHeader(c)),
                  ),
              ],
            ),
          );
    if (mounted && card != null && document!.cards.contains(card) && document!.visible(card.layer)) {
      focusDocumentTarget(card);
    }
  }

  @override
  void insertLectureTime(StudyCard card) {
    final p = lecturePosition.value;
    if (p == null || canvasScope.edits.textSaving) return;
    final label = fmtClock(p.seconds * 1000);
    final id = lectureLinks.resolve(card, TimeRef('', p.seconds)).lectureId;
    final text = id == p.lectureId ? '[$label] ' : '[$label](${lectureTimeUri(p.lectureId, p.seconds)}) ';
    final value = canvasScope.edits.textInput.value;
    final range = value.selection.isValid ? value.selection : TextSelection.collapsed(offset: value.text.length);
    canvasScope.edits.textInput.value = TextEditingValue(
      text: value.text.replaceRange(range.start, range.end, text),
      selection: TextSelection.collapsed(offset: range.start + text.length),
    );
    canvasScope.edits.textFocus.requestFocus();
  }
}

enum _RememberTime { once, timestamp, card }

class _CourseRecordingChoices extends StatefulWidget {
  const _CourseRecordingChoices({required this.api, required this.course, required this.choose});
  final Api api;
  final Course course;
  final ValueChanged<String> choose;
  @override
  State<_CourseRecordingChoices> createState() => _CourseRecordingChoicesState();
}

class _CourseRecordingChoicesState extends State<_CourseRecordingChoices> {
  Future<dynamic>? lectures;
  @override
  Widget build(BuildContext context) => ExpansionTile(
    title: Text(widget.course.title),
    onExpansionChanged: (open) {
      if (open && lectures == null) {
        final request = widget.api.get('/api/courses/${Uri.encodeComponent(widget.course.id)}/lectures');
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
              for (final l in rows) ListTile(title: Text(l.title), onTap: () => widget.choose(l.id)),
            ],
          );
        },
      ),
    ],
  );
}

String recordingTitle(DateTime time) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '${l10n.drawerRecordLabel} ${time.year}-${two(time.month)}-${two(time.day)} '
      '${two(time.hour)}-${two(time.minute)}.m4a';
}

String takeKey(String workspace, String cardId) => sha256.convert(utf8.encode('$workspace/$cardId')).toString();

mixin CanvasAudio on MediaBase {
  Future<File> _localTake(String cardId) async {
    final root = await getApplicationSupportDirectory();
    final dir = Directory(file_path.join(root.path, 'recordings'));
    await dir.create(recursive: true);
    final key = takeKey(widget.apiWorkspace, cardId);
    return File(file_path.join(dir.path, '$key.m4a'));
  }

  @override
  Future<void> closeMicrophone(AudioRecorder recorder) async {
    try {
      await recorder.stop();
    } finally {
      await recorder.dispose();
    }
  }

  @override
  Future<void> startRecording() async {
    final d = document;
    if (d == null || recordingTransition || microphone != null || !d.editable(d.activeLayer)) {
      return;
    }
    if (!d.canAddObjects()) {
      toast(l10n.studyCardLimit, kind: ToastKind.warning);
      return;
    }
    update(() => recordingTransition = true);
    final recorder = AudioRecorder();
    var owned = false;
    try {
      if (!await recorder.hasPermission()) {
        if (mounted) {
          toast(l10n.studyRecordPermission, kind: ToastKind.warning);
        }
        return;
      }
      if (!mounted || document != d || !d.editable(d.activeLayer)) return;
      final id = studyId(), file = await _localTake(id);
      if (!mounted || document != d) return;
      await recorder.start(const RecordConfig(encoder: AudioEncoder.aacLc, numChannels: 1), path: file.path);
      if (!mounted || document != d || !d.editable(d.activeLayer)) return;
      if (!d.canAddObjects()) {
        toast(l10n.studyCardLimit, kind: ToastKind.warning);
        return;
      }
      final now = DateTime.now();
      final card = StudyCard(
        id: id,
        type: 'text',
        layer: d.activeLayer,
        title: recordingTitle(now),
        generation: 'audio-recording',
        rect: Rect.fromCenter(
          center: canvasScope.viewport.toWorld(canvasScope.viewport.size.center(Offset.zero)),
          width: 380,
          height: 112,
        ),
      );
      d.checkpoint();
      d.cards.add(card);
      microphone = recorder;
      owned = true;
      recordingCard = id;
      recordingStarted = now;
      d.changed();
      await canvasScope.mount.flush(commitEditor: false);
    } catch (e) {
      if (mounted) toast(errorText(e, fallback: l10n.drawerRecordingFailure), kind: ToastKind.error);
    } finally {
      if (!owned) await closeMicrophone(recorder);
      if (mounted) update(() => recordingTransition = false);
    }
  }

  @override
  Future<void> finishRecording() async {
    final recorder = microphone, id = recordingCard, d = document;
    if (recorder == null || id == null || recordingTransition) return;
    update(() {
      recordingTransition = true;
      microphone = null;
      recordingCard = null;
    });
    try {
      await closeMicrophone(recorder);
      if (!mounted || d == null || document != d) return;
      final card = d.cards.where((c) => c.id == id).firstOrNull;
      if (card != null) await _publishTake(d, card);
    } catch (e) {
      if (mounted) toast(errorText(e, fallback: l10n.drawerRecordingFailure), kind: ToastKind.error);
    } finally {
      if (mounted) update(() => recordingTransition = false);
    }
  }

  Future<void> _publishTake(StudyDocument d, StudyCard card) async {
    final file = await _localTake(card.id);
    if (!mounted || document != d) return;
    if (!await file.exists()) {
      if (mounted) toast(l10n.studyRecordMissing, kind: ToastKind.warning);
      return;
    }
    if (!mounted || document != d) return;
    await canvasScope.transfer.fillImport(
      d,
      card,
      StudyImportFile(card.title, file.length, file.openRead),
      null,
      false,
    );
    if (!mounted || document != d) return;
    final saved = d.cards.where((c) => c.id == card.id && c.type == 'video').firstOrNull;
    if (saved != null && await canvasScope.mount.flush(commitEditor: false)) await file.delete();
  }

  @override
  Widget recordingBody(StudyCard card) {
    if (canvasScope.transfer.importProgress.containsKey(card.id)) {
      return canvasScope.transfer.importBody(card);
    }
    final active = recordingCard == card.id;
    final start = recordingStarted;
    return Center(
      child: TextButton.icon(
        icon: Icon(active ? Icons.stop_circle_outlined : Icons.mic_outlined),
        onPressed: recordingTransition ? null : () => active ? finishRecording() : _publishTake(document!, card),
        label: active && start != null
            ? StreamBuilder<int>(
                stream: Stream.periodic(const Duration(seconds: 1), (i) => i),
                builder: (context, snapshot) {
                  final elapsed = DateTime.now().difference(start);
                  final seconds = elapsed.inSeconds.remainder(60).toString().padLeft(2, '0');
                  return Text('${l10n.studyRecordStop}  ${elapsed.inMinutes}:$seconds');
                },
              )
            : Text(l10n.studyRecordRecover),
      ),
    );
  }
}

/// A short push-to-talk take stays in memory. Only a separate, one-shot tap
/// can authorize retrying that exact take without an installed local model.
class DrawerVoice extends StatefulWidget {
  const DrawerVoice({super.key, required this.api, required this.append, required this.warn, required this.enabled});
  final Api api;
  final ValueChanged<String> append, warn;
  final bool enabled;
  @override
  State<DrawerVoice> createState() => _DrawerVoiceState();
}

class _DrawerVoiceState extends State<DrawerVoice> with WidgetsBindingObserver {
  AudioRecorder? _recorder;
  final _pcm = BytesBuilder();
  StreamSubscription<Uint8List>? _stream;
  Timer? _limit;
  bool _pressed = false, _waiting = false;
  String? _retry;
  int? _pointer;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _retry = null;
      unawaited(_release(cancel: true));
    }
  }

  Future<void> _start(int pointer) async {
    if (!widget.enabled || _pressed || _waiting || _recorder != null) return;
    _pointer = pointer;
    _pcm.clear();
    setState(() {
      _pressed = true;
      _retry = null;
    });
    final mic = AudioRecorder();
    _recorder = mic;
    try {
      if (!await mic.hasPermission()) {
        if (mounted) widget.warn(l10n.studyRecordPermission);
        return;
      }
      if (!mounted || !_pressed) return;
      final audio = await mic.startStream(
        const RecordConfig(encoder: AudioEncoder.pcm16bits, numChannels: 1, sampleRate: 16000),
      );
      if (!mounted || !_pressed) {
        await mic.cancel();
        return;
      }
      _stream = audio.listen((bytes) {
        if (_pcm.length + bytes.length <= 1920000) _pcm.add(bytes);
      }, onError: (Object error) => unawaited(_release(cancel: true)));
      _limit = Timer(const Duration(seconds: 60), _release);
    } catch (e) {
      if (mounted) widget.warn(errorText(e, fallback: l10n.drawerVoiceFailure));
    } finally {
      if (_stream == null && _recorder == mic) {
        _recorder = null;
        await mic.dispose();
        if (mounted) setState(() => _pressed = false);
      }
    }
  }

  Future<void> _release({bool cancel = false}) async {
    final mic = _recorder, stream = _stream;
    _limit?.cancel();
    _pointer = null;
    _pressed = false;
    if (mounted) setState(() {});
    if (mic == null || stream == null) return;
    _recorder = null;
    _stream = null;
    _waiting = true;
    try {
      await mic.stop();
      if (!cancel && mounted && _pcm.length >= 3200) await _transcribe(base64Encode(_pcm.takeBytes()));
    } catch (e) {
      if (mounted) widget.warn(errorText(e, fallback: l10n.drawerVoiceFailure));
    } finally {
      await stream.cancel();
      await mic.dispose();
      _pcm.clear();
      if (mounted) setState(() => _waiting = false);
    }
  }

  Future<void> _transcribe(String audio, {bool cloud = false}) async {
    if (!mounted) return;
    setState(() {
      _waiting = true;
      _retry = null;
    });
    try {
      final result = await widget.api.post('/api/asr/transcribe', {
        'pcm': audio,
        'allow_cloud': cloud,
      }, const Duration(minutes: 2));
      if (mounted) widget.append(result['text'] as String);
    } catch (e) {
      if (!mounted) return;
      if (!cloud && e is ApiError && e.status == 412) {
        setState(() => _retry = audio);
        widget.warn(l10n.drawerCloudOnce);
      } else {
        widget.warn(errorText(e, fallback: l10n.drawerVoiceFailure));
      }
    } finally {
      if (mounted) setState(() => _waiting = false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pressed = false;
    _limit?.cancel();
    final mic = _recorder;
    if (mic != null && _stream != null) {
      _recorder = null;
      unawaited(_stream!.cancel());
      unawaited(mic.cancel().whenComplete(mic.dispose));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final retry = _retry;
    if (retry != null) {
      return PopupMenuButton<bool>(
        tooltip: l10n.drawerCloudOnce,
        icon: const Icon(Icons.cloud_upload_outlined, size: 18),
        onSelected: (allowed) {
          if (allowed) {
            unawaited(_transcribe(retry, cloud: true));
          } else {
            setState(() => _retry = null);
          }
        },
        itemBuilder: (_) => [
          PopupMenuItem(value: true, child: Text(l10n.drawerCloudOnce)),
          PopupMenuItem(value: false, child: Text(l10n.commonCancel)),
        ],
      );
    }
    return Tooltip(
      message: l10n.drawerPTT,
      triggerMode: TooltipTriggerMode.manual,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (e) => _start(e.pointer),
        onPointerUp: (e) {
          if (e.pointer == _pointer) unawaited(_release());
        },
        onPointerCancel: (e) {
          if (e.pointer == _pointer) unawaited(_release(cancel: true));
        },
        child: SizedBox.square(
          dimension: 36,
          child: Icon(
            _waiting
                ? Icons.hourglass_top
                : _pressed
                ? Icons.mic
                : Icons.mic_none,
            color: !widget.enabled
                ? Theme.of(context).disabledColor
                : _pressed
                ? Theme.of(context).colorScheme.error
                : Theme.of(context).colorScheme.onSurfaceVariant,
            size: 18,
          ),
        ),
      ),
    );
  }
}

mixin StudyClipTranscription on MediaBase {
  @override
  Future<void> transcribeClip(StudyDocument doc, StudyCard card) async {
    final video = localVideoKeys[card.id]?.currentState;
    final lecture = card.type == 'lecture';
    final from = lecture
        ? widget.ctl.position.value.inMilliseconds
        : video?.positionMs ?? localVideoTimes[card.id] ?? 0;
    final duration = lecture ? widget.ctl.duration.inMilliseconds : video?.session?.duration.inMilliseconds ?? 0;
    final to = duration > 0 ? math.min(duration, from + 30000) : from + 30000;
    if (from >= to) {
      toast(l10n.studyClipNoSpeech);
      return;
    }
    if (!await canvasScope.mount.flush() || !context.mounted || document != doc || !doc.cards.contains(card)) {
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (_) =>
          _ClipTranscriptDialog(api: widget.api, canvas: widget.apiWorkspace, card: card.id, from: from, to: to),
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
    final api = widget.api, canvas = widget.canvas;
    final task = await api.prepareStudyMedia(canvas, {
      'object_id': widget.card,
      'from_ms': widget.from,
      'to_ms': widget.to,
      'transcribe': true,
      'frame': false,
    });
    final id = task['id'] as String;
    var running = true;
    try {
      while (mounted) {
        final current = await api.studyMediaTask(canvas, id);
        if (current['state'] != 'running') {
          running = false;
          if (current['state'] != 'done') {
            throw FormatException(current['message'] as String? ?? l10n.studyVideoUnavailable);
          }
          final text = (current['result']?['text'] as String? ?? '').trim();
          return text.isEmpty ? l10n.studyClipNoSpeech : text;
        }
        await Future<void>.delayed(const Duration(milliseconds: 400));
      }
      return '';
    } finally {
      if (running) await api.cancelStudyMedia(canvas, id);
    }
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
          child: SelectableText(snapshot.hasError ? errorText(snapshot.error!) : snapshot.data!),
        );
      },
    ),
    actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.commonClose))],
  );
}
