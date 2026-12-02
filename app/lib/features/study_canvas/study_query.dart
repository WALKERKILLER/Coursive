import 'dart:convert';

import 'study_document.dart';

const maxStudySources = 24;

int studySourceCount(Map query) {
  final objects = query['objects'] as List? ?? const [];
  final ink = (query['selection']?['stroke_ids'] as List?)?.isNotEmpty == true;
  return objects.length + (ink ? 1 : 0) +
      (query['include_video'] == true && !objects.contains('lecture') ? 1 : 0);
}

/// Drop stale live references without rewriting historical answers or citations.
Map<String, dynamic> reconcileStudyQuery(
  Map<String, dynamic> query,
  StudyDocument document,
) {
  final out = jsonDecode(jsonEncode(query)) as Map<String, dynamic>;
  final visible = document.layers
      .where((l) => l.visible)
      .map((l) => l.id)
      .toSet();
  final cards = document.cards
      .where((c) => visible.contains(c.layer))
      .map((c) => c.id)
      .toSet();
  final chosen = ((out['objects'] as List?) ?? [])
      .where(cards.contains)
      .toSet();
  if (out.containsKey('objects')) out['objects'] = chosen.toList();
  // The daemon can append lecture subtitles independently of objects.
  // Removing that binding must also revoke its context flag and time scope.
  if (!chosen.contains('lecture')) {
    if (out.containsKey('include_video')) out['include_video'] = false;
    // The daemon restores zero defaults on read; they carry no video scope.
    // Preserve them so reopening a PDF-only conversation is not a repair.
    for (final field in ['video_ms', 'from_ms', 'to_ms']) {
      if (out[field] != 0) out.remove(field);
    }
  }
  for (final key in [
    'selections',
    'object_pages',
    'object_video_ms',
    'video_ranges',
  ]) {
    final values = out[key] as Map?;
    values?.removeWhere((id, _) => !chosen.contains(id));
  }
  final selection = out['selection'] as Map?;
  if (selection != null) {
    final object = selection['object_id'];
    if (object != null && object != '' && !chosen.contains(object)) {
      out['selection'] = {};
    } else if (selection['stroke_ids'] is List) {
      final strokes = document.strokes
          .where((s) => visible.contains(s.layer))
          .map((s) => s.id)
          .toSet();
      selection['stroke_ids'] = (selection['stroke_ids'] as List)
          .where(strokes.contains)
          .toList();
    }
  }
  return out;
}

/// Recovers a missing sidecar's local scope from anchors on an existing aside.
Map<String, dynamic> studyAsideQuery(List<StudyAnchor> anchors) {
  final objects = {for (final a in anchors) if (a.objectId.isNotEmpty) a.objectId};
  final ink = anchors.where((a) => a.strokeIds.isNotEmpty).firstOrNull;
  final selections = <String, Map<String, dynamic>>{};
  for (final a in anchors) {
    if (a.objectId.isEmpty || a.strokeIds.isNotEmpty) continue;
    if (a.region != null || a.id.startsWith('md-') && a.end > a.start) {
      selections[a.objectId] = {
        'object_id': a.objectId,
        if (a.region != null) 'region': a.json()['region'],
        if (a.id.startsWith('md-') && a.end > a.start) ...{'start': a.start, 'end': a.end},
      };
    }
  }
  return {
    'objects': objects.toList(),
    'selection': ink == null ? selections.values.firstOrNull ?? <String, dynamic>{} : {
      'object_id': ink.objectId, 'stroke_ids': ink.strokeIds,
      if (ink.region != null) 'region': ink.json()['region'],
    },
    'selections': selections,
    'object_pages': {for (final a in anchors) if (a.kind == 'pdf' && a.page > 0) a.objectId: a.page},
    'include_video': objects.contains('lecture'),
    for (final a in anchors)
      if (a.objectId == 'lecture' && a.timeEndMs > a.timeStartMs) ...{'from_ms': a.timeStartMs, 'to_ms': a.timeEndMs},
    'video_ranges': {for (final a in anchors) if (a.kind == 'video' && a.objectId != 'lecture' && a.timeEndMs > a.timeStartMs)
      a.objectId: [a.timeStartMs, a.timeEndMs]},
  };
}
