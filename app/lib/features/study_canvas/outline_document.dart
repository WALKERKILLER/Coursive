import 'dart:convert';

/// FNV-1a 64 of a saved note body; a different hash later means the note
/// changed somewhere else.
String outlineNoteHash(String body) {
  var h = BigInt.parse('cbf29ce484222325', radix: 16);
  final prime = BigInt.parse('100000001b3', radix: 16);
  final mask = (BigInt.one << 64) - BigInt.one;
  for (final b in utf8.encode(body)) {
    h = ((h ^ BigInt.from(b)) * prime) & mask;
  }
  return h.toRadixString(16).padLeft(16, '0');
}

/// Archived proposals remain readable alongside the conversation that produced them.
String? archivedOutlineText(Map turn) {
  final proposal = (turn['result'] as Map?)?['outline_proposal'];
  if (proposal is! Map) return null;
  final lines = <String>[
    if (proposal['title'] case final String title) title,
    for (final section in (proposal['sections'] as List? ?? const []).whereType<Map>()) ...[
      if (section['heading'] case final String heading) '## $heading',
      for (final item in (section['items'] as List? ?? const []).whereType<Map>())
        if (item['text'] case final String text) '- $text',
    ],
  ];
  return lines.isEmpty ? null : lines.join('\n\n');
}
