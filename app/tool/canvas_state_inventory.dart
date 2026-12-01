import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/diagnostic/diagnostic.dart';
import 'package:path/path.dart' as path;

/// Matches field elements, including the implicit accessors on assignment targets.
class _FieldUses extends GeneralizingAstVisitor<void> {
  _FieldUses(this.fields, this.file);
  final Map<FieldElement, Set<String>> fields;
  final String file;

  void record(Element? element) {
    final target = element is PropertyAccessorElement
        ? element.variable
        : element;
    fields[target?.baseElement]?.add(file);
  }

  @override
  void visitNode(AstNode node) {
    if (node is SimpleIdentifier) record(node.element);
    if (node is CompoundAssignmentExpression) {
      record(node.readElement);
      record(node.writeElement);
    }
    super.visitNode(node);
  }
}

Future<void> main(List<String> args) async {
  final source = args.isEmpty
      ? File.fromUri(
          Platform.script.resolve(
            '../lib/features/study_canvas/study_canvas.dart',
          ),
        )
      : File(args.single);
  final entry = path.normalize(source.absolute.path);
  final contexts = AnalysisContextCollection(includedPaths: [entry]);
  try {
    final result = await contexts
        .contextFor(entry)
        .currentSession
        .getResolvedLibrary(entry);
    if (result is! ResolvedLibraryResult) {
      throw StateError('Cannot resolve ${source.path}');
    }
    final state = result.element.getClass('StudyCanvasState');
    if (state == null) throw StateError('Missing StudyCanvasState');
    final fields = {
      for (final field in state.fields)
        if (field.isOriginDeclaration) field: <String>{},
    };
    final units = {for (final unit in result.units) unit.path: unit};
    String relative(String file) => path.posix.joinAll(
      path.split(path.relative(file, from: path.dirname(entry))),
    );
    for (final unit in units.values) {
      final error = unit.diagnostics
          .where((d) => d.severity == Severity.error)
          .firstOrNull;
      if (error != null) {
        throw StateError('${relative(unit.path)}: ${error.message}');
      }
      unit.unit.accept(_FieldUses(fields, relative(unit.path)));
    }
    final report = <String, Object>{};
    for (final field in fields.keys) {
      final fragment = field.firstFragment;
      final file = fragment.libraryFragment.source.fullName;
      report[field.name!] = {
        'file': relative(file),
        'line': units[file]!.lineInfo
            .getLocation(fragment.nameOffset!)
            .lineNumber,
        'used_by': fields[field]!.toList()..sort(),
      };
    }
    stdout.writeln(const JsonEncoder.withIndent('  ').convert(report));
  } finally {
    await contexts.dispose();
  }
}
