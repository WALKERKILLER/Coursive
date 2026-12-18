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
final _opening = RegExp(r'^[ \t]*(`{3,}|~{3,})(.*)\r?$');
String? fabricFenceMarker(String line) => _opening.firstMatch(line)?[1];
bool closesFabricFence(String line, String marker) {
  final candidate = line.trim();
  if (marker.isEmpty || !candidate.startsWith(marker)) return false;
  final unit = marker.codeUnitAt(0);
  for (var i = marker.length; i < candidate.length; i++) {
    if (candidate.codeUnitAt(i) != unit) return false;
  }
  return true;
}

final _language = RegExp(r'^ui:([^\s]+)');
final _title = RegExp(r'(\s|^)title\s*=\s*"([^"]*)"');
final _field = RegExp(r'^([a-zA-Z_]\w*(?:\s+\w+)?)\s*[:：]\s*(.*)$');
final fabricEdge = RegExp(
  r'^([\w-]+)(?:\[(.*?)\])?\s*->\s*([\w-]+)(?:\[(.*?)\])?\s*(?:[:：]\s*(.*))?$',
);

final _compactRef = RegExp(r'^kind\s*[:：]\s*(\w+)\s+id\s*[:：]\s*(\S+)$');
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
// Escaped delimiters belong to the Markdown cell, including a final \|.
int fabricPipe(String line, [int start = 0]) {
  var escaped = false;
  for (var i = start; i < line.length; i++) {
    final unit = line.codeUnitAt(i);
    if (unit == 0x7c && !escaped) return i;
    escaped = unit == 0x5c && !escaped;
  }
  return -1;
}

List<String> fabricCells(String input, {bool table = true}) {
  final line = input.trim();
  final parts = <String>[];
  var start = table && line.startsWith('|') ? 1 : 0;
  for (var i = fabricPipe(line, start); i >= 0; i = fabricPipe(line, start)) {
    parts.add(line.substring(start, i).trim());
    start = i + 1;
  }
  if (!table || start != line.length || parts.isEmpty) {
    parts.add(line.substring(start).trim());
  }
  return parts;
}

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
  (String, String)? get reference {
    if (kind != 'ref' || !closed || fallback) return null;
    final type = value('kind'), id = value('id');
    if (!const {'quiz', 'timeline', 'plugin'}.contains(type) ||
        id.isEmpty ||
        id.length > 160) {
      return null;
    }
    return (type, id);
  }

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
  String kind = '',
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
    final ref = kind == 'ref' ? _compactRef.firstMatch(item) : null;
    if (ref != null) {
      fields.addAll([('kind', ref[1]!), ('id', ref[2]!)]);
      continue;
    }
    final m = _field.firstMatch(item);
    if ((kind == 'cards' || kind == 'steps' || kind == 'compare') &&
        item.contains('|') &&
        !const {'cols', 'title', 'verdict'}.contains(m?[1]?.toLowerCase())) {
      fields.add(('', item));
      continue;
    }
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
        if (closesFabricFence(take(), marker)) {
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
          header.length > _maxBytes ||
          utf8.encode(header).length > _maxBytes ||
          body.length > _maxBytes ||
          utf8.encode(body).length > _maxBytes ||
          '\n'.allMatches(body).length +
                  (closed || !body.endsWith('\n') ? 1 : 0) >
              _maxLines;
      yield FabricBlock(
        kind,
        closed ? source() : text.substring(start),
        body,
        invalid
            ? []
            : parseFabricLines(
                body,
                header: header,
                kind: kind,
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
      // The GFM separator is markup, not a row. Keep a single record in
      // the reader's wrapping table so small examples fit without scrolling.
      if (rows.length >= 3) yield upgrade('table', rows);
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

class FabricQuestion {
  FabricQuestion(this.prompt);
  final String prompt;
  final choices = <String>[];
  String answer = '', why = '';
  int? correct;
}

List<FabricQuestion> fabricQuestions(FabricBlock block) {
  final questions = <FabricQuestion>[];
  for (final (key, text) in block.fields) {
    if (key == 'q') {
      questions.add(FabricQuestion(text));
      continue;
    }
    final q = questions.lastOrNull;
    if (q == null) continue;
    switch (key) {
      case 'a':
        for (final option in text.split('|').map((s) => s.trim())) {
          if (option.startsWith('*')) {
            q.correct = q.choices.length;
            q.answer = option.substring(1).trim();
          }
          q.choices.add(option.replaceFirst(RegExp(r'^\*\s*'), ''));
        }
      case 'answer':
        q.answer = text;
      case 'why':
        q.why = text;
    }
  }
  return questions;
}
