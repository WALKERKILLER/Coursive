import 'dart:io';

import 'package:path/path.dart' as path;

import '../../core/api.dart';
import '../../l10n/l10n.dart';
import '../player/pdf_dock.dart';
import 'study_canvas_persistence.dart';
import 'study_document.dart';

/// A canvas shares one native working copy between a PDF card and its pages.
class StudyCanvasPapers {
  StudyCanvasPapers({
    required this.host,
    required this.libraryRoot,
    required this.openNative,
  });

  final CanvasHostAdapter Function() host;
  final String? Function() libraryRoot;
  final Future<DockPDF> Function(String, String) openNative;
  final _files = <(String, String), Future<DockPDF>>{};
  bool _closed = false;

  Future<Map> page(StudyCard card, int number) async {
    final canvas = host();
    return await canvas.api.canvasPdfPage(canvas.id, card.source, number)
        as Map;
  }

  Future<DockPDF> open(StudyCard card) async {
    if (_closed) throw StateError(l10n.pdfDockChanged);
    final canvas = host(), root = libraryRoot();
    final scope = canvas.standalone
        ? 'notebooks/${canvas.notebookId}'
        : canvas.player?.lecture?.dir;
    if (root == null || scope == null) throw StateError(l10n.pdfDockChanged);
    if (path.posix.isAbsolute(card.source) ||
        path.posix.normalize(card.source) != card.source) {
      throw StateError(l10n.pdfDockChanged);
    }
    final base = path.normalize(root);
    final source = path.normalize(path.join(base, card.source));
    final folder = path.normalize(path.join(base, scope, 'courseware'));
    final assets = path.normalize(path.join(base, scope, 'study-assets'));
    if (!path.isWithin(assets, source) || !path.isWithin(base, folder)) {
      throw StateError(l10n.pdfDockChanged);
    }
    final title = path.basenameWithoutExtension(card.title);
    final output = path.join(folder, '$title${l10n.pdfDockSuffix}.pdf');
    final key = (source, output);
    return _files.putIfAbsent(key, () async {
      try {
        await Directory(folder).create(recursive: true);
        return await openNative(source, output);
      } catch (_) {
        _files.remove(key);
        rethrow;
      }
    });
  }

  Future<Map> expandedPage(
    StudyCard card,
    int number, {
    required bool native,
  }) async {
    final reference = card.source;
    try {
      return await page(card, number);
    } on ApiError catch (e) {
      if (!native || e.status >= 400 && e.status < 500) rethrow;
    } catch (_) {
      if (!native) rethrow;
    }
    if (_closed) throw StateError(l10n.pdfDockChanged);
    final base = libraryRoot();
    if (base == null || card.source != reference)
      throw StateError(l10n.pdfDockChanged);
    final pdf = await open(card);
    final relative = path.posix.join(
      path.posix.dirname(reference),
      'canvas-page-$number.png',
    );
    final target = File(path.joinAll([base, ...path.posix.split(relative)]));
    await target.parent.create(recursive: true);
    if (!await target.exists()) {
      final tmp = File('${target.path}.${studyId()}.tmp');
      try {
        await tmp.writeAsBytes(await pdf.render(number), flush: true);
        await tmp.rename(target.path);
      } finally {
        if (await tmp.exists()) await tmp.delete();
      }
    }
    final size = pdf.sizes[number - 1];
    return {
      'file': relative,
      'width': size.width,
      'height': size.height,
      'text': number == card.page ? card.text : '',
    };
  }

  Future<void> close() async {
    _closed = true;
    final pending = _files.values.toList();
    _files.clear();
    await Future.wait(
      pending.map((file) async {
        try {
          await (await file).close();
        } catch (_) {
          // Opening or closing failed after the canvas left the route.
        }
      }),
    );
  }
}
