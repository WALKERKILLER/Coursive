import 'dart:convert';

import 'study_document.dart';

const maxStudySources = 24;

int studySourceCount(Map query) {
  final objects = query['objects'] as List? ?? const [];
  final ink = (query['selection']?['stroke_ids'] as List?)?.isNotEmpty == true;
  return objects.length + (ink ? 1 : 0);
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
  final cards = {for (final card in document.cards) if (visible.contains(card.layer)) card.id: card};
  final chosen = ((out['objects'] as List?) ?? [])
      .where(cards.containsKey)
      .toSet();
  if (out.containsKey('objects')) out['objects'] = chosen.toList();
  for (final key in [
    'selections',
    'object_pages',
    'object_video_ms',
    'video_ranges',
  ]) {
    final values = out[key] as Map?;
    values?.removeWhere((id, _) => !chosen.contains(id) ||
        ((key == 'video_ranges' || key == 'object_video_ms') &&
            cards[id]?.type != 'video'));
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
    'video_ranges': {for (final a in anchors) if (a.kind == 'video' && a.objectId.isNotEmpty && a.timeEndMs > a.timeStartMs)
      a.objectId: [a.timeStartMs, a.timeEndMs]},
  };
}
