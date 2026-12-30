import 'dart:collection';
import 'dart:convert' show utf8;
import 'dart:ui';

import '../../../core/locator.dart';
import '../../plugins/selection_context.dart';

export '../../../core/locator.dart' show StudyAnchor;

class StudyBlock {
  StudyBlock({
    required this.type,
    this.text = '',
    this.items = const [],
    this.columns = const [],
    this.rows = const [],
    this.language = '',
    this.hint = '',
    this.answer = '',
  });
  final String type;
  String text, language, hint, answer;
  List<String> items, columns;
  List<List<String>> rows;
  Map<String, dynamic> json() => {
    'type': type,
    'text': text,
    'items': items,
    'columns': columns,
    'rows': rows,
    'language': language,
    'hint': hint,
    'answer': answer,
  };
  factory StudyBlock.fromJson(Map m) => StudyBlock(
    type: '${m['type']}',
    text: '${m['text'] ?? ''}',
    items: (m['items'] as List? ?? []).cast<String>(),
    columns: (m['columns'] as List? ?? []).cast<String>(),
    rows: [for (final r in m['rows'] as List? ?? []) (r as List).cast<String>()],
    language: '${m['language'] ?? ''}',
    hint: '${m['hint'] ?? ''}',
    answer: '${m['answer'] ?? ''}',
  );
  StudyBlock copy() => StudyBlock(
    type: type,
    text: text,
    items: List.of(items),
    columns: List.of(columns),
    rows: [for (final row in rows) List.of(row)],
    language: language,
    hint: hint,
    answer: answer,
  );
  String get plainText => [
    text,
    ...items,
    columns.join(' | '),
    ...rows.map((r) => r.join(' | ')),
    hint,
    answer,
  ].where((s) => s.isNotEmpty).join('\n');
}

enum StudyCardEdge { top, right, bottom, left }

class StudyConnection {
  StudyConnection(
    this.id,
    this.from,
    this.to,
    this.label, {
    this.fromEdge,
    this.toEdge,
    this.color = 0,
    this.direction = "forward",
    this.anchorLink,
    this.showLabel = false,
  });
  final AnchorLink? anchorLink;
  final String id, from, to;
  String label, direction;
  int color;
  bool showLabel;
  final StudyCardEdge? fromEdge, toEdge;

  StudyConnection copy({
    String? from,
    String? to,
    StudyCardEdge? fromEdge,
    AnchorLink? anchorLink,
    StudyCardEdge? toEdge,
  }) => StudyConnection(
    id,
    from ?? this.from,
    to ?? this.to,
    label,
    anchorLink: anchorLink ?? this.anchorLink?.retarget(from ?? this.from, to ?? this.to),
    fromEdge: fromEdge ?? this.fromEdge,
    toEdge: toEdge ?? this.toEdge,
    color: color,
    direction: direction,
    showLabel: showLabel,
  );

  Map<String, dynamic> json() => {
    'id': id,
    if (anchorLink != null) 'anchor_link': anchorLink!.json(),
    'from': from,
    'to': to,
    'label': label,
    if (color != 0) 'color': color,
    if (direction != 'forward') 'direction': direction,
    if (showLabel) 'show_label': true,
    if (fromEdge != null) 'from_edge': fromEdge!.name,
    if (toEdge != null) 'to_edge': toEdge!.name,
  };
  factory StudyConnection.fromJson(Map m) => StudyConnection(
    '${m['id']}',
    '${m['from']}',
    '${m['to']}',
    '${m['label']}',
    anchorLink: AnchorLink.read(m['anchor_link']),
    color: (m['color'] as num?)?.toInt() ?? 0,
    direction: const {'both', 'none'}.contains(m['direction']) ? m['direction'] as String : 'forward',
    showLabel: m['show_label'] == true,
    fromEdge: StudyCardEdge.values.where((edge) => edge.name == m['from_edge']).firstOrNull,
    toEdge: StudyCardEdge.values.where((edge) => edge.name == m['to_edge']).firstOrNull,
  );
}

class StudySelection {
  String? objectId;
  int start = 0, end = 0;
  Rect? region;
  final strokeIds = <String>{};
  void clear() {
    objectId = null;
    start = end = 0;
    region = null;
    strokeIds.clear();
  }

  Map<String, dynamic> json() => {
    'object_id': objectId ?? '',
    'start': start,
    'end': end,
    if (region != null) 'region': [region!.left, region!.top, region!.width, region!.height],
    'stroke_ids': strokeIds.toList(),
  };
}

class StudyCue {
  const StudyCue(this.start, this.end, this.text);
  final int start, end;
  final String text;

  Map<String, dynamic> json() => {'start_ms': start, 'end_ms': end, 'text': text};

  SelectionContext? selection(String cardId, String mediaRef, int from, int to) {
    if (from < 0 || to <= from || to > text.length) return null;
    return SelectionContext.parse({
      'kind': 'subtitle',
      'media_ref': mediaRef,
      'card_id': cardId,
      'start_ms': start,
      'end_ms': end,
      'quote': text.substring(from, to),
      'sentence': text,
    });
  }

  bool matches(Map data) =>
      data['start_ms'] == start &&
      data['end_ms'] == end &&
      data['sentence'] == text &&
      data['quote'] is String &&
      text.contains(data['quote'] as Pattern);
}

class StudyTranscript {
  StudyTranscript._(this.provider, this.ref, this.cues, this.digest);
  final String provider, ref;
  final String? digest;
  final List<StudyCue> cues;
  static final _id = RegExp(r'^[A-Za-z0-9_.:-]{1,256}$');
  static final _source = RegExp(r'^[a-z][a-z0-9-]{1,31}/[a-z][a-z0-9-]{1,31}$');

  static StudyTranscript? recording(String? lecture, List<StudyCue> cues) {
    if (lecture == null || !_id.hasMatch(lecture) || cues.isEmpty || cues.length > 10000) {
      return null;
    }
    var bytes = 0, previous = 0;
    for (final cue in cues) {
      if (cue.start < previous ||
          cue.end <= cue.start ||
          cue.end > 604800000 ||
          cue.text.length > 8192 ||
          cue.text.trim().isEmpty) {
        return null;
      }
      // Match pluginfabric.Transcript.Valid, including a separator per cue.
      bytes += utf8.encode(cue.text).length + 1;
      if (bytes > 780000) return null;
      previous = cue.start;
    }
    return StudyTranscript._('', lecture, List.unmodifiable(cues), null);
  }

  static StudyTranscript? read(dynamic raw) {
    if (raw is! Map) return null;
    final provider = raw['provider'], ref = raw['media_ref'];
    final digest = raw['video_sha256'], entries = raw['cues'];
    if (provider is! String ||
        ref is! String ||
        entries is! List ||
        entries.length > 10000 ||
        provider.isNotEmpty && !_source.hasMatch(provider) ||
        digest != null && (provider.isEmpty || digest is! String || !RegExp(r'^[a-f0-9]{64}$').hasMatch(digest))) {
      return null;
    }
    final cues = <StudyCue>[];
    for (final entry in entries) {
      if (entry is! Map) return null;
      final start = entry['start_ms'], end = entry['end_ms'], text = entry['text'];
      if (start is! int || end is! int || text is! String) return null;
      cues.add(StudyCue(start, end, text));
    }
    final data = recording(ref, cues);
    if (data == null) return null;
    return StudyTranscript._(provider, data.ref, data.cues, digest as String?);
  }

  Map<String, String> get media => {'provider': provider, 'media_ref': ref, 'video_sha256': ?digest};
  Map<String, dynamic> json() => {
    ...media,
    'cues': [for (final cue in cues) cue.json()],
  };
  StudyCue? find(Map data) => data['media_ref'] == ref ? cues.where((c) => c.matches(data)).firstOrNull : null;
}
