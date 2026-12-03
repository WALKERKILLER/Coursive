import 'dart:async';

import 'package:flutter/material.dart';
import 'package:file_selector/file_selector.dart';

import '../../core/api.dart';
import '../study_canvas/canvas_page.dart';

import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../l10n/l10n.dart';
import '../../widgets/states.dart';

// Independent documents share the editor and identity across both entry points.
// Design: docs/decisions/0038-independent-canvas-documents.md.
Future<void> createDocument(BuildContext context, String courseId) =>
    startCanvas(context, packIds: [if (courseId.isNotEmpty) courseId]);

Future<void> startCanvas(
  BuildContext context, {
  String? title,
  List<String> packIds = const [],
  List<XFile> files = const [],
  String intent = '',
  List<String> initialPaths = const [],
}) async {
  final api = context.read<AppState>().api;
  try {
    final created = await api.createCanvas(
      title: title,
      packIds: packIds,
      initialFiles: initialPaths,
    ) as Map;
    if (!context.mounted) return;
    await openNotebook(
      context,
      created['id'] as String,
      created['title'] as String,
      packIds: packIds,
      files: files,
      intent: intent,
      discardIfEmpty: title == null,
    );
  } catch (e) {
    if (context.mounted) showSnack(context, '$e');
  }
}

void touchCanvasOpened(BuildContext context, String canonicalId) {
  _recordOpened(context.read<AppState>().api, canonicalId);
}

void _recordOpened(Api api, String canonicalId) {
  unawaited(
    api
        .patchCanvas(canonicalId, {
          'last_opened_at': DateTime.now().millisecondsSinceEpoch ~/ 1000,
        })
        .catchError((_) {}),
  );
}

Future<void> openCanvasSummary(
  BuildContext context,
  Map canvas, {
  String? focusCard,
}) async {
  final id = canvas['id'] as String;
  touchCanvasOpened(context, id);
  await openNotebook(
    context,
    id,
    canvas['title'] as String,
    packIds: List<String>.from(canvas['pack_ids'] ?? []),
    focusCard: focusCard,
  );
}

Future<void> openNotebook(
  BuildContext context,
  String id,
  String title, {
  List<String> packIds = const [],
  List<XFile> files = const [],
  String intent = '',
  bool discardIfEmpty = false,
  String? focusCard,
}) async {
  final api = context.read<AppState>().api;
  final canonicalId = id.startsWith('lec:') || id.startsWith('nb:') ? id : 'nb:$id';
  final checkEmpty = await Navigator.of(context, rootNavigator: true)
      .push<bool>(
        MaterialPageRoute(
          builder: (_) => CanvasPage(
            id: canonicalId,
            title: title,
            packIds: packIds,
            files: files,
            intent: intent,
            discardIfEmpty: discardIfEmpty,
            focusCard: focusCard,
          ),
        ),
      );
  if (checkEmpty != true) return;
  try {
    await api.deleteCanvas(canonicalId, onlyEmpty: true);
  } on ApiError catch (e) {
    if (e.status == 409) {
      _recordOpened(api, canonicalId);
    } else if (e.status != 404 && context.mounted) {
      showSnack(context, l10n.canvasCleanupFailed(e.toString()));
    }
  } catch (e) {
    if (context.mounted) {
      showSnack(context, l10n.canvasCleanupFailed(e.toString()));
    }
  }
}

Future<void> chooseCanvasForMaterial(
  BuildContext context,
  String pack,
  String rel,
  String name, {
  String? lecture,
}) async {
  final api = context.read<AppState>().api;
  try {
    final items = (await api.listCanvases() as List).cast<Map>();
    if (!context.mounted) return;
    final id = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              leading: const Icon(Icons.add),
              title: Text(l10n.canvasStartNew),
              onTap: () => Navigator.pop(sheet, ''),
            ),
            for (final c in items)
              ListTile(
                leading: const Icon(Icons.gesture),
                title: Text(c['title']),
                onTap: () => Navigator.pop(sheet, c['id']),
              ),
          ],
        ),
      ),
    );
    if (!context.mounted || id == null) return;
    if (id.isEmpty) {
      if (lecture == null) {
        await startCanvas(
          context,
          title: name,
          packIds: [pack],
          initialPaths: [rel],
        );
      } else {
        final canvas = await api.createCanvas(lectureId: lecture);
        if (context.mounted) await openCanvasSummary(context, canvas);
      }
    } else {
      final canvas = lecture == null
          ? await api.attachCanvasMaterial(id, pack, rel)
          : await api.attachCanvasLecture(id, pack, lecture);
      if (context.mounted) await openCanvasSummary(context, canvas);
    }
  } catch (e) {
    if (context.mounted) showSnack(context, '$e');
  }
}
