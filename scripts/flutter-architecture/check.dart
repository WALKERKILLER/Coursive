// Run from scripts/flutter-architecture. --graph prints every local edge;
// --cycles prints exactly the edges to compare against the reviewed baseline.
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:collection/collection.dart';
import 'package:path/path.dart' as p;

Map<String, Set<String>> libraryGraph(Directory root) {
  final imports = <String, Set<String>>{};
  final owners = <String, String>{};

  for (final file
      in root.listSync(recursive: true, followLinks: false).whereType<File>()) {
    if (!file.path.endsWith('.dart')) continue;
    final name = p.posix.joinAll(
      p.split(p.relative(file.path, from: root.path)),
    );
    final targets = imports[name] = {};
    String? local(StringLiteral literal) {
      final uri = Uri.parse(literal.stringValue!);
      if (uri.scheme == 'package' && uri.pathSegments.first == 'coursive') {
        return p.posix.joinAll(uri.pathSegments.skip(1));
      }
      if (uri.hasScheme) return null;
      return Uri(path: name).resolveUri(uri).path;
    }

    final unit = parseString(
      content: file.readAsStringSync(),
      path: file.path,
    ).unit;
    for (final directive in unit.directives) {
      if (directive is PartDirective) {
        final part = local(directive.uri);
        if (part == null || owners.containsKey(part)) {
          throw StateError('Invalid part ownership: $name -> $part');
        }
        owners[part] = name;
      } else if (directive is NamespaceDirective) {
        for (final uri in [
          directive.uri,
          for (final c in directive.configurations) c.uri,
        ]) {
          final target = local(uri);
          if (target != null) targets.add(target);
        }
      }
    }
  }

  for (final part in owners.keys) {
    if (!imports.containsKey(part)) throw StateError('Missing part: $part');
  }

  String ownerOf(String name) {
    final seen = <String>{};
    while (owners.containsKey(name)) {
      if (!seen.add(name)) throw StateError('Cyclic part ownership at $name');
      name = owners[name]!;
    }
    return name;
  }

  final libraries = <String, Set<String>>{};
  for (final source in imports.entries) {
    final edges = libraries.putIfAbsent(ownerOf(source.key), () => {});
    for (final target in source.value) {
      if (!imports.containsKey(target)) {
        throw StateError('Missing library: ${source.key} -> $target');
      }
      edges.add(ownerOf(target));
    }
  }
  return libraries;
}

List<String> cycleEdges(Map<String, Set<String>> graph) {
  return [
    for (final component in stronglyConnectedComponents(graph))
      for (final source in component)
        for (final target in graph[source]!.where(component.contains))
          '$source -> $target',
  ]..sort();
}

void main(List<String> args) {
  final graph = libraryGraph(Directory('../../app/lib'));
  if (args.length == 1 && args.single == '--graph') {
    final sources = graph.keys.toList()..sort();
    for (final source in sources) {
      stdout.writeln(
        '$source: ${(graph[source]!.toList()..sort()).join(', ')}',
      );
    }
    return;
  }
  final cycles = cycleEdges(graph);
  if (args.length == 1 && args.single == '--cycles') {
    for (final edge in cycles) {
      stdout.writeln(edge);
    }
    return;
  }
  if (args.isNotEmpty)
    throw ArgumentError('Expected --graph, --cycles or no option');
  final baseline = File('cycles.txt').readAsLinesSync().toSet();
  final actual = cycles.toSet();
  final added = actual.difference(baseline);
  final removed = baseline.difference(actual);
  if (added.isNotEmpty || removed.isNotEmpty) {
    for (final edge in added) {
      stderr.writeln('New cyclic dependency: $edge');
    }
    for (final edge in removed) {
      stderr.writeln('Remove resolved dependency from cycles.txt: $edge');
    }
    exitCode = 1;
    return;
  }
  stdout.writeln(
    '${graph.length} Flutter libraries, ${actual.length} reviewed cyclic dependencies.',
  );
}
