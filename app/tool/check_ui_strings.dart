import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

/// Directly rendered labels. Ignore protocol values, comments and lookup keys.
class _Labels extends RecursiveAstVisitor<void> {
  final labels = <String, List<int>>{};
  static final chinese = RegExp(r'\p{Script=Han}', unicode: true);

  void record(AstNode node, String text) {
    if (!chinese.hasMatch(text)) return;
    AstNode child = node;
    while (child.parent != null) {
      final parent = child.parent!;
      if (parent is IndexExpression || parent is MapLiteralEntry) return;
      if (parent is ArgumentList) {
        final call = parent.parent;
        final name = switch (call) {
          MethodInvocation() => call.methodName.name,
          InstanceCreationExpression() => call.constructorName.type.name.lexeme,
          _ => '',
        };
        final shown = child is NamedExpression
            ? const {
                'tooltip',
                'labelText',
                'hintText',
                'semanticLabel',
                'semanticsLabel',
                'helperText',
                'errorText',
                'text',
                'message',
                'label',
                'title',
                'subtitle',
              }.contains(child.name.label.name)
            : const {
                'Text',
                'SelectableText',
                '_toast',
                'showSnack',
              }.contains(name);
        if (shown) (labels[text] ??= []).add(node.offset);
        return;
      }
      child = parent;
    }
  }

  @override
  void visitSimpleStringLiteral(SimpleStringLiteral node) =>
      record(node, node.value);
  @override
  void visitInterpolationString(InterpolationString node) =>
      record(node, node.value);
}

List<String> newLabels(String path, String before, String after) {
  final old = _Labels();
  parseString(content: before, path: path).unit.accept(old);
  final current = parseString(content: after, path: path);
  final next = _Labels();
  current.unit.accept(next);
  return [
    for (final entry in next.labels.entries)
      for (final offset in entry.value.skip(old.labels[entry.key]?.length ?? 0))
        '$path:${current.lineInfo.getLocation(offset).lineNumber}  ${entry.key}',
  ];
}

void main(List<String> args) {
  final root = Directory.fromUri(Platform.script.resolve('../../'));
  String git(List<String> args) {
    final result = Process.runSync('git', args, workingDirectory: root.path);
    if (result.exitCode != 0) throw StateError(result.stderr.toString());
    return result.stdout as String;
  }

  final ref = args.isEmpty ? 'HEAD' : args.single;
  final base = git([
    'rev-parse',
    '--verify',
    '--end-of-options',
    '$ref^{commit}',
  ]).trim();
  final tracked = git([
    'ls-tree',
    '-r',
    '-z',
    '--name-only',
    base,
    '--',
    'app/lib',
  ]).split('\x00').toSet();
  final paths =
      {
        ...git([
          'diff',
          '--no-renames',
          '--name-only',
          '-z',
          '--diff-filter=ACMT',
          base,
          '--',
          'app/lib',
        ]).split('\x00'),
        ...git([
          'ls-files',
          '-z',
          '--others',
          '--exclude-standard',
          '--',
          'app/lib',
        ]).split('\x00'),
      }.where(
        (path) => path.endsWith('.dart') && !path.startsWith('app/lib/l10n/'),
      );
  final errors = <String>[];
  for (final path in paths) {
    final before = tracked.contains(path) ? git(['show', '$base:$path']) : '';
    final after = File('${root.path}/$path').readAsStringSync();
    errors.addAll(newLabels(path, before, after));
  }
  if (errors.isNotEmpty) {
    stderr.writeln(
      'Move new UI text into app_zh.arb and run flutter gen-l10n.',
    );
    stderr.writeln(errors.join('\n'));
    exitCode = 1;
  } else {
    stdout.writeln('check-ui-strings: OK (${paths.length} changed Dart files)');
  }
}
