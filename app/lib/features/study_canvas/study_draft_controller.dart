import '../../core/api.dart';

/// Review commands target the daemon's pending operations and commit history.
/// Only a successful document read installs accepted cards in the editor.
class StudyDraftController {
  StudyDraftController({
    required this.api,
    required this.canvas,
    required this.flush,
    required this.reloadDocument,
    required this.changed,
    required this.reportError,
  });

  final Api api;
  final String canvas;
  final Future<bool> Function() flush;
  final Future<bool> Function() reloadDocument;
  final void Function() changed;
  final void Function(Object) reportError;
  List<Map> _drafts = const [], _commits = const [];
  List<Map> get drafts => _drafts;
  List<Map> get commits => _commits;
  bool get busy => _busy;

  bool _closed = false, _busy = false;
  int _read = 0;

  void dispose() {
    _closed = true;
    _read++;
  }

  Future<void> refresh() async {
    if (_closed) return;
    final sequence = ++_read;
    try {
      final raw = await Future.wait([
        api.listCanvasDrafts(canvas),
        api.canvasCommits(canvas),
      ]);
      if (sequence != _read) return;
      final drafts = List<Map>.unmodifiable((raw[0] as List).whereType<Map>());
      final commits = List<Map>.unmodifiable((raw[1] as List).whereType<Map>());
      if (_drafts.isEmpty &&
          _commits.isEmpty &&
          drafts.isEmpty &&
          commits.isEmpty) {
        return;
      }
      _drafts = drafts;
      _commits = commits;
      changed();
    } catch (e) {
      if (sequence == _read && (_drafts.isNotEmpty || _commits.isNotEmpty)) {
        reportError(e);
      }
    }
  }

  Future<bool> review(String draft, String? operation, bool accept) {
    final ids = operation == null ? null : [operation];
    return _mutate(() async {
      if (accept) {
        final result = await api.applyCanvasDraft(
          canvas,
          draft,
          operations: ids,
        );
        return result['commit'] != null;
      }
      await api.rejectCanvasDraft(canvas, draft, operations: ids);
      return true;
    }, reload: accept);
  }

  Future<bool> revert(String commit) => _mutate(() async {
    await api.revertCanvasCommit(canvas, commit);
    return true;
  }, reload: true);

  Future<bool> _mutate(
    Future<bool> Function() write, {
    required bool reload,
  }) async {
    if (_closed || _busy) return false;
    _busy = true;
    _read++;
    changed();
    try {
      if (!await flush() || _closed) return false;
      if (!await write() || _closed) return false;
      return !reload || await reloadDocument();
    } catch (e) {
      if (!_closed) reportError(e);
      return false;
    } finally {
      // The daemon can commit even if the response or the next read is lost.
      await refresh();
      _busy = false;
      if (!_closed) changed();
    }
  }
}
