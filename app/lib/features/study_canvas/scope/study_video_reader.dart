import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/android_bridge.dart';
import '../../../core/api.dart';
import '../../../core/format.dart';
import '../../../core/models.dart';
import '../../../l10n/l10n.dart';
import '../../../theme/prefs.dart';
import '../../../widgets/states.dart';
import '../../player/lecture_player.dart';
import '../../player/playback_focus.dart';
import '../../player/player_view.dart';
import '../../player/recording_page_builder.dart';
import '../model/study_document.dart';
import '../readers/study_canvas_local_video.dart';
import 'canvas_ports.dart';

mixin StudyVideoReader on MaterialReaderBase {
  void focusReader(StudyCard card);

  Future<LinkedRecording?> _recordingInfo(StudyCard card) {
    final key = (card.sourceLectureId, card.originalPath);
    return canvasScope.media.recordings.putIfAbsent(key, () async {
      try {
        final detail = await widget.api.get('/api/lectures/${Uri.encodeComponent(key.$1)}');
        final videos = (detail['assets'] as List? ?? const []).whereType<Map>().where(
          (asset) => asset['kind'] == 'video',
        );
        // The lecture player resolves the first recording. Attachments can
        // share the lecture directory without sharing its timeline.
        if (videos.firstOrNull?['path'] != key.$2) return null;
        final lecture = detail['lecture'] as Map?;
        final playback = detail['playback'] as Map?;
        return (
          lectureId: key.$1,
          paths: {key.$2},
          chapters: [for (final row in jsonList(detail['timeline']).whereType<Map>()) Chapter(row.cast())],
          bookmarks: [for (final row in jsonList(detail['bookmarks']).whereType<Map>()) Bookmark(row.cast())],
          hasCaptions:
              ((lecture?['segments'] as num?) ?? 0) > 0 ||
              (detail['assets'] as List? ?? const []).whereType<Map>().any((a) => a['kind'] == 'transcript'),
          duration: (lecture?['duration_s'] as num? ?? 0).toInt() * 1000,
          position: (playback?['position_ms'] as num? ?? 0).toInt(),
        );
      } catch (_) {
        canvasScope.media.recordings.remove(key); // Retry offline metadata on the next action.
        return null;
      }
    });
  }

  Widget _videoPoster(StudyCard card) {
    final poster = card.source.toLowerCase().endsWith('.jpg')
        ? Image.network(
            widget.api.fileUrl(card.source),
            fit: BoxFit.contain,
            cacheWidth: 448,
            excludeFromSemantics: true,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          )
        : null;
    final prefs = context.watch<UiPrefs?>();
    return FutureBuilder(
      future: card.sourceLectureId.isEmpty || card.originalPath.isEmpty ? null : _recordingInfo(card),
      builder: (_, snapshot) => EmbeddedVideoPreview(
        poster: poster,
        rate: canvasScope.media.videoRates[card.id] ?? prefs?.defaultSpeed ?? 1,
        onRate: (rate) => update(() => canvasScope.media.videoRates[card.id] = rate),
        captions: snapshot.data?.hasCaptions == true ? prefs?.showSubtitles : null,
        onCaptions: () => prefs?.update((p) => p.showSubtitles = !p.showSubtitles),
        onBookmark: snapshot.data == null
            ? null
            : () async {
                final info = snapshot.data!;
                try {
                  final mark = await LecturePlayer.bookmarkAt(
                    widget.api,
                    info.lectureId,
                    canvasScope.media.localVideoTimes[card.id] ?? info.position,
                  );
                  canvasScope.media.recordings.remove((card.sourceLectureId, card.originalPath));
                  if (mounted) {
                    toast(l10n.playerBookmarkAdded(fmtClock(mark.tMs)), kind: ToastKind.success);
                  }
                } catch (_) {
                  if (mounted) {
                    toast(l10n.studyVideoUnavailable, kind: ToastKind.warning);
                  }
                }
              },
        durationMs: snapshot.data?.duration ?? 0,
        positionMs: canvasScope.media.localVideoTimes[card.id] ?? snapshot.data?.position ?? 0,
        onPlay: () => openVideo(card, expanded: false),
        onExpand: () => openVideo(card, expanded: true),
        onSeek: (ms) => openVideo(card, expanded: false, at: ms),
      ),
    );
  }

  final _videoLinks = <String, String>{};
  final _offsets = <String, int>{};
  @override
  Future<void> openVideo(StudyCard card, {required bool expanded, int? at, bool paused = false}) async {
    final focus = PlaybackFocus.instance;
    final ticket = focus.request();
    final ref = card.mediaRef;
    final anchor = at ?? canvasScope.media.localVideoTimes[card.id] ?? 0;
    final reconnect = MediaReconnect(canvasScope, card);
    try {
      if (ref != null) {
        final resolved = await reconnect.resolve();
        if (!reconnect.current || !focus.current(ticket)) return;
        _videoLinks.remove(card.id);
        _offsets.remove(card.id);
        switch (resolved['kind']) {
          case 'bound':
            final offset = resolved['offset_ms'] as int;
            _offsets[card.id] = offset;
            at = (anchor + offset).clamp(0, 604800000);
          case 'asset':
            break;
          case 'lecture':
            await playReadingReference(resolved['lecture_id'] as String, at, ticket: ticket);
            return;
          case 'link':
            _videoLinks[card.id] = widget.api.uri('/api/sources/links/stream', {
              'provider': ref.provider,
              'media_ref': ref.id,
              'token': widget.api.token,
            }).toString();
          case 'public':
            final url = ref.at(anchor);
            if (url == null || !await launchUrl(url, mode: LaunchMode.externalApplication)) {
              await reconnect.read(anchor);
            }
            return;
          default:
            await reconnect.read(anchor);
            return;
        }
      }
      if (expanded) {
        if (at != null) {
          canvasScope.media.localVideoTimes[card.id] = at - (_offsets[card.id] ?? 0);
        }
        focusReader(card);
        return;
      }
      update(() => canvasScope.media.activeLocalVideo = card.id);
      await WidgetsBinding.instance.endOfFrame;
      if (mounted && focus.current(ticket) && canvasScope.media.activeLocalVideo == card.id) {
        while (canvasScope.media.localVideoKeys[card.id]?.currentState == null &&
            canvasScope.viewport.fly.isAnimating) {
          await WidgetsBinding.instance.endOfFrame;
          if (!mounted || !focus.current(ticket) || canvasScope.media.activeLocalVideo != card.id) {
            return;
          }
        }
        final video = canvasScope.media.localVideoKeys[card.id]?.currentState;
        if (paused && video != null) {
          await video.seekPaused(at ?? 0, ticket: ticket);
          return;
        }
        if (video == null || !await video.play(ticket: ticket, at: at)) {
          if (ref != null && focus.current(ticket)) {
            await reconnect.read(anchor);
            return;
          }
          if (mounted && focus.current(ticket)) {
            toast(l10n.studyVideoUnavailable, kind: ToastKind.warning);
          }
        }
      }
    } catch (_) {
      if (ref != null && reconnect.current && focus.current(ticket)) {
        await reconnect.read(anchor);
      } else if (mounted) {
        toast(l10n.studyVideoUnavailable, kind: ToastKind.warning);
      }
    }
  }

  Widget videoBody(StudyCard card) => canvasScope.media.activeLocalVideo != card.id
      ? _videoPoster(card)
      : CanvasLocalVideo(
          key: canvasScope.media.localVideoKeys.putIfAbsent(card.id, () => GlobalKey<CanvasLocalVideoState>()),
          url:
              _videoLinks[card.id] ??
              (card.path.isEmpty || _offsets.containsKey(card.id)
                  ? widget.api.studyMediaUrl(widget.canvasId, card.id)
                  : widget.api.fileUrl(card.path)),
          api: widget.api,
          title: card.title,
          onUnavailable: card.transcript == null
              ? null
              : () => showDialog<void>(
                  context: context,
                  builder: (_) => Dialog(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 720, maxHeight: 640),
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: canvasScope.transfer.transcriptBody(card),
                      ),
                    ),
                  ),
                ),
          prepare: canvasScope.mount.flush,
          posterUrl: card.source.toLowerCase().endsWith('.jpg') ? widget.api.fileUrl(card.source) : null,
          linked: () =>
              card.sourceLectureId.isEmpty || card.originalPath.isEmpty ? Future.value(null) : _recordingInfo(card),
          rate: canvasScope.media.videoRates[card.id],
          onRate: (rate) => canvasScope.media.videoRates[card.id] = rate,
          focused: focusedMaterial?.id == card.id,
          onReady: () {
            if (mounted && focusedMaterial == card) update(() {});
          },
          initialMs: _offsets.containsKey(card.id)
              ? ((canvasScope.media.localVideoTimes[card.id] ?? 0) + _offsets[card.id]!).clamp(0, 604800000)
              : canvasScope.media.localVideoTimes[card.id],
          onPosition: (position) {
            final ms = (position - (_offsets[card.id] ?? 0)).clamp(0, 604800000);
            canvasScope.media.localVideoTimes[card.id] = ms;
            if (canvasScope.media.activeLocalVideo == card.id) {
              canvasScope.media.publishPosition(card.sourceLectureId, ms);
            }
          },
        );

  @override
  Future<void> playReadingReference(String lecture, int? ms, {int? ticket}) async {
    if (!mounted || lecture.isEmpty) return;
    final focus = PlaybackFocus.instance;
    final request = ticket ?? focus.request();
    if (!focus.current(request)) return;
    final recording = lecture != widget.player?.lectureId
        ? null
        : document!.cards.where((card) => card.type == 'lecture').firstOrNull;
    if (recording != null && !widget.ctl.mediaLoading && widget.ctl.mediaError == null && widget.ctl.source != null) {
      returnToMaterial = focusedMaterial;
      openMaterialReader(recording);
      try {
        await widget.ctl.playFrom(ms ?? widget.ctl.position.value.inMilliseconds, ticket: request);
      } catch (_) {
        if (mounted) toast(l10n.studyVideoUnavailable, kind: ToastKind.warning);
      }
      return;
    }
    await widget.player?.pause();
    if (!context.mounted || !focus.current(request) || ModalRoute.isCurrentOf(context) != true) {
      return;
    }
    final buildRecording = context.read<RecordingPageBuilder>();
    final origin = document;
    await Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(
        builder: (_) => Provider<CanvasRecordingPosition>.value(
          value: (id, position) {
            if (mounted && document == origin && id == lecture) {
              canvasScope.media.publishPosition(id, position.inMilliseconds);
            }
          },
          child: buildRecording(lectureId: lecture, startMs: ms, playbackTicket: request),
        ),
      ),
    );
  }
}

class MediaReconnect {
  MediaReconnect(this.owner, this.card);
  final CanvasScope owner;
  final StudyCard card;
  String get path => '${owner.widget.api.canvasPath(owner.widget.canvasId)}/media-binding';
  bool get current => owner.mounted && owner.document?.cardById(card.id) == card;

  Future<Map> _request(String action, {String? file, String? srt, int offset = 0, bool batch = false}) async =>
      await owner.widget.api.post(path, {
        'action': action,
        if (!batch) 'object_id': card.id,
        'path': ?file,
        'srt': ?srt,
        'offset_ms': offset,
      }, const Duration(minutes: 10)) as Map;

  Future<Map> resolve() async {
    if (!await owner.mount.flush() || !current) throw FormatException(l10n.studySelectionChanged);
    return _request('resolve');
  }

  Future<void> read(int ms) async {
    if (!current) return;
    final timeline = card.transcript;
    if (timeline == null) {
      await choose();
      return;
    }
    await showDialog<void>(context: owner.context, builder: (_) => TranscriptMoment(timeline, ms));
  }

  Future<void> choose() async {
    if (!current) return;
    int offset = 0;
    final choice = await showDialog<String>(
      context: owner.context,
      builder: (ctx) => SimpleDialog(
        title: Text(l10n.mediaReconnect),
        children: [
          if (card.mediaRef?.sha256.isNotEmpty == true) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: TextField(
                decoration: InputDecoration(labelText: l10n.mediaOffset, hintText: '0'),
                keyboardType: const TextInputType.numberWithOptions(signed: true),
                onChanged: (s) => offset = int.tryParse(s.trim()) ?? 0,
              ),
            ),
            SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'match'), child: Text(l10n.mediaFile)),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, 'folder'),
              child: Text(Platform.isAndroid ? l10n.mediaPickMany : l10n.mediaFolder),
            ),
          ],
          if (card.transcript != null)
            SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'read'), child: Text(l10n.mediaRead)),
          if (card.mediaRef?.kind == 'provider')
            SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'provider'), child: Text(l10n.mediaCaptions)),
          SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'srt'), child: Text(l10n.mediaSrt)),
          if (card.mediaRef?.sha256.isNotEmpty == true)
            SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'forget'), child: Text(l10n.mediaDetach)),
        ],
      ),
    );
    if (choice == null || !current) return;
    try {
      if (choice == 'read') {
        await read(owner.media.localVideoTimes[card.id] ?? 0);
        return;
      }
      if (!await owner.mount.flush() || !current) return;
      if (choice == 'forget') {
        await _request('forget');
        if (current) {
          owner.update(() => owner.media.activeLocalVideo = null);
          owner.toast(l10n.mediaForgot);
        }
        return;
      }
      if (choice == 'srt' || choice == 'provider') {
        final d = owner.document!, edit = d.edit;
        String? srt;
        if (choice == 'srt') {
          if (Platform.isAndroid) {
            final files = await AndroidBridge.pickCanvasMaterials(['srt'], multiple: false);
            if (files.isEmpty) return;
            final buffer = <int>[];
            await for (final part in files.single.openRead()) {
              if (buffer.length + part.length > 2 << 20) throw FormatException(l10n.studySelectionImageLimit);
              buffer.addAll(part);
            }
            srt = utf8.decode(buffer);
          } else {
            final file = await openFile(
              acceptedTypeGroups: [
                const XTypeGroup(label: 'SRT', extensions: ['srt']),
              ],
            );
            if (file == null) return;
            if (await file.length() > 2 << 20) throw FormatException(l10n.studySelectionImageLimit);
            srt = await file.readAsString();
          }
          if (srt.trim().isEmpty) throw FormatException(l10n.studySelectionEmpty);
        }
        final track = StudyTranscript.read(await _request('subtitles', srt: srt));
        if (!current || track == null || !d.editable(card.layer) || d.edit != edit) {
          throw FormatException(l10n.studySelectionChanged);
        }
        d.checkpoint();
        card.transcript = track;
        d.changed();
        await owner.mount.flush();
        await read(owner.media.localVideoTimes[card.id] ?? 0);
        return;
      }
      int count = 0;
      final batch = choice == 'folder';
      if (Platform.isAndroid) {
        final files = await AndroidBridge.pickCanvasMaterials(['mp4', 'mov', 'mkv', 'webm', 'm4v'], multiple: batch);
        if (files.isEmpty) return;
        try {
          for (final f in files) {
            if (!current) return;
            final result = await owner.widget.api.upload(
              path,
              {'upload': '1', if (!batch) 'object_id': card.id, 'offset_ms': '$offset'},
              f.openRead(),
              f.length ?? -1,
            );
            count += result['matched'] as int;
          }
        } finally {
          await AndroidBridge.releaseCanvasMaterials(files);
        }
      } else {
        final picked = batch ? await getDirectoryPath() : (await openFile())?.path;
        if (picked == null || !current) return;
        final result = await _request('match', file: picked, offset: offset, batch: batch);
        count = result['matched'] as int;
      }
      if (!current) return;
      if (count > 0) owner.update(() => owner.media.activeLocalVideo = null);
      owner.toast(count == 0 ? l10n.mediaNoMatch : '${l10n.mediaConnected} ($count)');
    } catch (e) {
      if (current) owner.toast(errorText(e));
    }
  }
}

int transcriptIndex(StudyTranscript timeline, int ms) {
  final at = timeline.cues.lastIndexWhere((c) => c.start <= ms);
  return at < 0 ? 0 : at;
}

class TranscriptMoment extends StatefulWidget {
  const TranscriptMoment(this.timeline, this.ms, {super.key});
  final StudyTranscript timeline;
  final int ms;
  @override
  State<TranscriptMoment> createState() => _TranscriptMomentState();
}

class _TranscriptMomentState extends State<TranscriptMoment> {
  late int selected = transcriptIndex(widget.timeline, widget.ms);
  late final controller = ScrollController(initialScrollOffset: (selected - 1).clamp(0, selected) * 80.0);
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(l10n.mediaRead),
    content: SizedBox(
      width: 560,
      height: 420,
      child: ListView.builder(
        controller: controller,
        itemCount: widget.timeline.cues.length,
        itemExtent: 80,
        itemBuilder: (context, i) {
          final cue = widget.timeline.cues[i];
          return ListTile(
            selected: i == selected,
            selectedTileColor: Theme.of(context).colorScheme.primaryContainer,
            leading: Text(fmtClock(cue.start)),
            title: Text(cue.text, maxLines: 3, overflow: TextOverflow.ellipsis),
            onTap: () => setState(() => selected = i),
            onLongPress: () => showDialog<void>(
              context: context,
              builder: (_) => AlertDialog(content: SingleChildScrollView(child: SelectableText(cue.text))),
            ),
          );
        },
      ),
    ),
    actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.commonClose))],
  );
}
