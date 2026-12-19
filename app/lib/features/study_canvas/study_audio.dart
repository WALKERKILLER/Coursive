import 'canvas_config.dart';
import 'canvas_ports.dart';
import '../../l10n/l10n.dart';
import '../../widgets/states.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/material.dart';
import 'package:path/path.dart' as file_path;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import 'study_document.dart';

String recordingTitle(DateTime time) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '录音 ${time.year}-${two(time.month)}-${two(time.day)} '
      '${two(time.hour)}-${two(time.minute)}.m4a';
}

String takeKey(String workspace, String cardId) =>
    sha256.convert(utf8.encode('$workspace/$cardId')).toString();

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
      if (mounted) toast(l10n.studyImportError('$e'), kind: ToastKind.error);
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
      if (mounted) toast(l10n.studyImportError('$e'), kind: ToastKind.error);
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
        onPressed: recordingTransition
            ? null
            : () => active ? finishRecording() : _publishTake(document!, card),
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
