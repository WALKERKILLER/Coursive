import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('core libraries have acyclic imports and do not import feature pages', () {
    final lib = Directory('lib').absolute.uri;
    final core = lib.resolve('core/');
    final features = lib.resolve('features/');
    final graph = <Uri, List<Uri>>{};
    final errors = <String>[];
    for (final file in Directory.fromUri(
      core,
    ).listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      final unit = parseString(
        content: file.readAsStringSync(),
        path: file.path,
      ).unit;
      final deps = graph[file.uri] = [];
      for (final directive in unit.directives.whereType<NamespaceDirective>()) {
        for (final literal in [
          directive.uri,
          ...directive.configurations.map((c) => c.uri),
        ]) {
          final uri = Uri.parse(literal.stringValue!);
          final target =
              uri.scheme == 'package' && uri.path.startsWith('coursive/')
              ? lib.resolve(uri.path.substring('coursive/'.length))
              : file.uri.resolveUri(uri);
          if (target.toString().startsWith(features.toString())) {
            errors.add(
              '${file.uri.pathSegments.last} imports ${target.pathSegments.last}',
            );
          }
          if (target.toString().startsWith(core.toString())) deps.add(target);
        }
      }
    }
    final visited = <Uri>{};
    final active = <Uri>[];
    void visit(Uri file) {
      if (visited.contains(file)) return;
      final at = active.indexOf(file);
      if (at >= 0) {
        errors.add(
          [
            ...active.skip(at),
            file,
          ].map((p) => p.pathSegments.last).join(' -> '),
        );
        return;
      }
      active.add(file);
      for (final dep in graph[file]!) {
        visit(dep);
      }
      active.removeLast();
      visited.add(file);
    }

    expect(graph, isNotEmpty);
    for (final file in graph.keys) {
      visit(file);
    }
    expect(errors, isEmpty);
  });
}
