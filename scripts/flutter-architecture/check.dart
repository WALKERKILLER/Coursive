// Run from scripts/flutter-architecture. --graph prints every local edge;
// --cycles prints exactly the edges to compare against the reviewed baseline.
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:collection/collection.dart';
import 'package:path/path.dart' as p;

Iterable<File> dartFiles(Directory root) => root
    .listSync(recursive: true, followLinks: false)
    .whereType<File>()
    .where((file) => file.path.endsWith('.dart'));

Iterable<Directive> directivesIn(File file) => parseString(
  content: file.readAsStringSync(),
  path: file.path,
).unit.directives;

Iterable<StringLiteral> dependencyUris(NamespaceDirective directive) => [
  directive.uri,
  for (final configuration in directive.configurations) configuration.uri,
];

Iterable<String> testSuiteImports(Directory root) sync* {
  for (final file in dartFiles(root)) {
    for (final directive in directivesIn(
      file,
    ).whereType<NamespaceDirective>()) {
      for (final target in dependencyUris(directive)) {
        final uri = Uri.parse(target.stringValue!);
        if ((!uri.hasScheme || uri.scheme == 'file') &&
            uri.path.endsWith('_test.dart')) {
          yield '${p.normalize(file.path)} -> ${target.stringValue}';
        }
      }
    }
  }
}

Map<String, Set<String>> libraryGraph(Directory root) {
  final imports = <String, Set<String>>{};
  final owners = <String, String>{};

  for (final file in dartFiles(root)) {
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

    for (final directive in directivesIn(file)) {
      if (name.startsWith(canvasRoot) &&
          (directive is PartDirective || directive is PartOfDirective)) {
        throw StateError('Canvas files must be standalone libraries: $name');
      }
      if (directive is PartDirective) {
        final part = local(directive.uri);
        if (part == null ||
            part.startsWith(canvasRoot) ||
            owners.containsKey(part)) {
          throw StateError('Invalid part ownership: $name -> $part');
        }
        owners[part] = name;
      } else if (directive is NamespaceDirective) {
        for (final uri in dependencyUris(directive)) {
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

const canvasRoot = 'features/study_canvas/';
const canvasFileLimit = 95;
const desk = '.';

/// Canvas folders by level; the canvas root composes them. A library may
/// import its own folder and lower levels, so folders that share a level stay
/// independent of each other.
const canvasLevels = {
  'model': 0,
  'camera': 1,
  'ink': 1,
  'readers': 1,
  'scope': 2,
  'selection': 3,
  desk: 4,
};

List<String> canvasLayerErrors(Map<String, Set<String>> graph) {
  String? folder(String library) => library.startsWith(canvasRoot)
      ? p.posix.dirname(library.substring(canvasRoot.length))
      : null;

  final errors = <String>[];
  // With parts forbidden, each library is one file. Check the entire folder
  // path so a new nested layer cannot inherit its parent's permissions.
  final canvas = graph.keys
      .where((name) => name.startsWith(canvasRoot))
      .toList();
  if (canvas.length > canvasFileLimit) {
    errors.add(
      '${canvas.length} canvas files exceed the limit of $canvasFileLimit',
    );
  }
  for (final source in canvas) {
    final from = folder(source)!;
    final level = canvasLevels[from];
    if (level == null) {
      errors.add('$source: unknown canvas folder $from');
      continue;
    }
    // Follow imports through other features too: a detour is still upward.
    final parent = <String, String?>{source: null};
    final queue = [source];
    for (var i = 0; i < queue.length; i++) {
      for (final target in graph[queue[i]]!) {
        if (parent.containsKey(target)) continue;
        parent[target] = queue[i];
        final to = folder(target);
        if (to == null) {
          queue.add(target);
        } else if (to != from && (canvasLevels[to] ?? 0) >= level) {
          final path = [target];
          for (String? at = queue[i]; at != null; at = parent[at]) {
            path.insert(0, at);
          }
          errors.add('$from must not depend on $to: ${path.join(' -> ')}');
        }
      }
    }
  }
  return errors..sort();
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
  final suiteImports = [
    ...testSuiteImports(Directory('../../app/test')),
    ...testSuiteImports(Directory('../../app/benchmark')),
  ];
  final layerErrors = canvasLayerErrors(graph);
  if (added.isNotEmpty ||
      removed.isNotEmpty ||
      layerErrors.isNotEmpty ||
      suiteImports.isNotEmpty) {
    for (final error in layerErrors) {
      stderr.writeln('Canvas layer: $error');
    }
    for (final edge in added) {
      stderr.writeln('New cyclic dependency: $edge');
    }
    for (final edge in removed) {
      stderr.writeln('Remove resolved dependency from cycles.txt: $edge');
    }
    for (final dependency in suiteImports) {
      stderr.writeln(
        'Executable test suite dependency: $dependency. '
        'Move shared fixtures into app/test/support.',
      );
    }
    exitCode = 1;
    return;
  }
  stdout.writeln(
    '${graph.length} Flutter libraries, ${actual.length} reviewed cyclic '
    'dependencies. Canvas layers, test and benchmark imports verified.',
  );
}
