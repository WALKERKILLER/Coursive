import 'dart:io';

import 'package:path/path.dart' as path;

import '../../core/api.dart';
import '../../l10n/l10n.dart';
import '../player/pdf_dock.dart';
import 'study_canvas_persistence.dart';
import 'study_document.dart';

class StudyPaperLease {
  StudyPaperLease(this.document, this._release);
  final Future<DockPDF> document;
  Future<void> Function()? _release;

  Future<void> release() async {
    final action = _release;
    _release = null;
    await action?.call();
  }
}

class _SharedPaper {
  _SharedPaper(this.document);
  final Future<DockPDF> document;
  int readers = 0;
}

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
  final _files = <(String, String), _SharedPaper>{};
  final _closing = <(String, String), Future<void>>{};
  bool _closed = false;

  Future<Map> page(StudyCard card, int number) async {
    final canvas = host();
    return await canvas.api.canvasPdfPage(canvas.id, card.source, number)
        as Map;
  }

  StudyPaperLease acquire(StudyCard card) {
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
    final shared = _files.putIfAbsent(key, () {
      final previous = _closing[key];
      return _SharedPaper(() async {
        await previous;
        await Directory(folder).create(recursive: true);
        return openNative(source, output);
      }());
    });
    shared.readers++;
    return StudyPaperLease(shared.document, () async {
      shared.readers--;
      await _retire(key, shared);
    });
  }

  Future<bool> _retire((String, String) key, _SharedPaper shared) async {
    if (shared.readers != 0 || _files[key] != shared) return true;
    late final DockPDF pdf;
    try {
      pdf = await shared.document;
    } catch (_) {
      if (_files[key] == shared) _files.remove(key);
      return true;
    }
    try {
      while (shared.readers == 0 && pdf.dirty) {
        await pdf.save();
      }
    } catch (_) {
      // Keep unsaved ink available when the reader returns to retry the save.
      return false;
    }
    if (shared.readers != 0 || _files[key] != shared) return true;
    _files.remove(key);
    final closing = _closing[key] = pdf.close();
    try {
      await closing;
      return true;
    } finally {
      if (_closing[key] == closing) _closing.remove(key);
    }
  }

  Future<bool> flushIdle() async {
    final results = await Future.wait([
      for (final entry in _files.entries.toList())
        if (entry.value.readers == 0) _retire(entry.key, entry.value),
    ]);
    return results.every((ok) => ok);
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
    if (base == null || card.source != reference) {
      throw StateError(l10n.pdfDockChanged);
    }
    final lease = acquire(card);
    try {
      final pdf = await lease.document;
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
    } finally {
      await lease.release();
    }
  }

  Future<void> close() async {
    _closed = true;
    await flushIdle();
    await Future.wait(_closing.values.toList());
  }
}
