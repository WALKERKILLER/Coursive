import 'dart:convert';

import 'package:crypto/crypto.dart';

const fabricKinds = {
  'steps',
  'formula',
  'plot',
  'check',
  'cards',
  'compare',
  'flow',
  'actions',
  'ref',
};
const maxFabricBlocks = 4;
const _maxBytes = 4096;
const _maxLines = 64;
final _opening = RegExp(r'^[ \t]*(`{3,}|~{3,})(.*)$');
final _language = RegExp(r'^ui:([^\s]+)');
final _title = RegExp(r'(\s|^)title\s*=\s*"([^"]*)"');
final _field = RegExp(r'^([a-zA-Z_]\w*(?:\s+\w+)?)\s*[:：]\s*(.*)$');
final _bullet = RegExp(r'^(?:[-*]|\d+[.)])\s+');
final _callout = RegExp(
  r'^ *> *\[!(theorem|proof|pitfall|tip|example|warning)\](-?) *(.*)$',
  caseSensitive: false,
);
final _task = RegExp(r'^ *[-*+] +\[([xX ])\] +(.*)$');
final _separator = RegExp(r'^\s*\|?\s*:?-+:?\s*(?:\|\s*:?-+:?\s*)+\|?\s*$');
final _details = RegExp(
  r'<details>\s*<summary>(.*?)</summary>(.*?)</details>',
  caseSensitive: false,
  dotAll: true,
);
final fabricMarkers = RegExp(r'\[\[(?:e|next):[^\]\n]*\]\]');

typedef FabricField = (String, String);
List<String> fabricCells(String line) => line
    .trim()
    .replaceFirst(RegExp(r'^\|'), '')
    .replaceFirst(RegExp(r'\|$'), '')
    .split(RegExp(r'(?<!\\)\|'))
    .map((v) => v.trim())
    .toList();

/// Offsets always address the unmodified UTF-16 source, including CRLF.
class FabricBlock {
  FabricBlock(
    this.kind,
    this.source,
    this.body,
    this.fields, {
    required this.start,
    required this.index,
    this.closed = true,
    this.fallback = false,
    this.tier0 = false,
  });
  final String kind, source, body;
  final List<FabricField> fields;
  final int start, index;
  final bool closed, fallback, tier0;
  int get end => start + source.length;
  Iterable<String> values(String key) =>
      fields.where((f) => f.$1 == key).map((f) => f.$2);
  String value(String key) => values(key).firstOrNull ?? '';
  String get title => value('title');
  List<String> get items => values('').toList();
  // Evidence is removed on promotion. The hash survives that edit.
  late final hash = sha256
      .convert(
        utf8.encode(
          source.replaceAll(fabricMarkers, '').replaceAll('\r\n', '\n').trim(),
        ),
      )
      .toString()
      .substring(0, 16);
}

List<FabricField> parseFabricLines(
  String body, {
  String header = '',
  bool closed = true,
}) {
  final title = _title.firstMatch(header);
  final fields = <FabricField>[if (title != null) ('title', title[2]!)];
  final lines = body.split('\n');
  if (!closed) lines.removeLast();
  for (final raw in lines) {
    final line = raw.trim();
    if (line.isEmpty || line == '---') continue;
    final item = line.replaceFirst(_bullet, '');
    final m = _field.firstMatch(item);
    if (m != null &&
        (item == line || const {'ask', 'seek', 'open_source'}.contains(m[1]))) {
      fields.add((
        m[1]!.toLowerCase().replaceAll(RegExp(r'\s+'), ' '),
        m[2]!.trim(),
      ));
    } else {
      fields.add(('', item));
    }
  }
  return fields;
}

/// Skip entire ordinary fences, including nested examples inside longer fences.
/// Each section starts with its document prefix count, independent of build order.
Iterable<FabricBlock> fabricBlocks(
  String text, {
  int preceding = 0,
  bool tier0 = false,
  bool streaming = true,
}) sync* {
  final lines = text.split('\n');
  var offset = 0;
  for (var i = 0; i < lines.length;) {
    final start = offset;
    String take() {
      final value = lines[i++];
      offset += value.length + (i < lines.length ? 1 : 0);
      return value.endsWith('\r')
          ? value.substring(0, value.length - 1)
          : value;
    }

    String source() =>
        text.substring(start, offset).replaceFirst(RegExp(r'\r?\n$'), '');
    final line = take();
    final fence = _opening.firstMatch(line);
    if (fence != null) {
      final marker = fence[1]!;
      final header = fence[2]!.trim();
      final language = _language.firstMatch(header);
      final from = offset;
      var to = text.length;
      var closed = false;
      while (i < lines.length) {
        final at = offset;
        final candidate = take().trim();
        if (candidate.startsWith(marker) &&
            candidate.split(marker[0]).every((v) => v.isEmpty)) {
          closed = true;
          to = at;
          break;
        }
      }
      if (language == null) continue;
      final kind = language[1]!;
      var body = text.substring(from, to);
      if (closed) body = body.replaceFirst(RegExp(r'\r?\n$'), '');
      final index = preceding++;
      final invalid =
          index >= maxFabricBlocks ||
          !fabricKinds.contains(kind) ||
          body.length > _maxBytes ||
          utf8.encode(body).length > _maxBytes ||
          '\n'.allMatches(body).length >= _maxLines;
      yield FabricBlock(
        kind,
        source(),
        body,
        invalid
            ? []
            : parseFabricLines(
                body,
                header: header,
                closed: closed || !streaming,
              ),
        start: start,
        index: index,
        closed: closed,
        fallback: invalid,
      );
      continue;
    }
    if (!tier0) continue;
    FabricBlock upgrade(String kind, List<FabricField> fields) => FabricBlock(
      kind,
      source(),
      source(),
      fields,
      start: start,
      index: preceding,
      tier0: true,
    );
    final call = _callout.firstMatch(line);
    final task = _task.firstMatch(line);
    if (call != null) {
      final content = <String>[];
      while (i < lines.length &&
          lines[i].trimLeft().startsWith('>') &&
          !_callout.hasMatch(lines[i])) {
        content.add(take().replaceFirst(RegExp(r'^ *> ?'), ''));
      }
      yield upgrade(call[1]!.toLowerCase(), [
        ('title', call[3]!),
        ('collapsed', call[2]!),
        ('', content.join('\n')),
      ]);
    } else if (task != null) {
      yield upgrade('task', [('checked', task[1]!.trim()), ('', task[2]!)]);
    } else if (line.trimLeft().toLowerCase().startsWith('<details>')) {
      final match = _details.matchAsPrefix(
        text,
        start + line.length - line.trimLeft().length,
      );
      if (match != null) {
        while (offset < match.end) {
          take();
        }
        yield upgrade('details', [
          ('title', match[1]!),
          ('collapsed', '-'),
          ('', match[2]!.trim() + text.substring(match.end, offset).trim()),
        ]);
      }
    } else if (line.contains('|') &&
        i + 1 < lines.length &&
        _separator.hasMatch(lines[i]) &&
        lines[i + 1].contains('|')) {
      take();
      final rows = <FabricField>[('cols', line)];
      while (i < lines.length &&
          lines[i].contains('|') &&
          !_opening.hasMatch(lines[i])) {
        rows.add(('', take()));
      }
      yield upgrade('table', rows);
    }
  }
}

String replaceFabricBlocks(String text, String Function(FabricBlock) convert) {
  final out = StringBuffer();
  var at = 0;
  for (final b in fabricBlocks(text, streaming: false)) {
    out
      ..write(text.substring(at, b.start))
      ..write(convert(b));
    at = b.end;
  }
  return (out..write(text.substring(at))).toString();
}
