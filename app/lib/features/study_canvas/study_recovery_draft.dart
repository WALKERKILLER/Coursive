import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'study_document.dart';

enum StudyRecoveryBase { unchanged, alreadySaved, changed }

/// Orders device-private recovery writes for each board, including reopening
/// a board before its previous view finishes writing the local checkpoint.
class StudyRecoveryDraft {
  StudyRecoveryDraft(this.key);

  final String key;
  static final _pending = <String, Future<void>>{};
  ({(StudyDocument, int, int, String) stamp, Future<void> write})? _checkpoint;

  Future<String?> read() async {
    await _pending[key];
    return (await SharedPreferences.getInstance()).getString(key);
  }

  Future<void> checkpoint(StudyDocument document) {
    final stamp = (
      document,
      document.edit,
      document.revision,
      document.baseHash,
    );
    final previous = _checkpoint;
    if (previous != null && previous.stamp == stamp) {
      return previous.write;
    }
    final snapshot = jsonEncode(document.json(includeView: false));
    final write = _replace(snapshot)
        .catchError((Object error, StackTrace stack) {
          if (_checkpoint?.stamp == stamp) {
            _checkpoint = null;
          }
          Error.throwWithStackTrace(error, stack);
        });
    _checkpoint = (stamp: stamp, write: write);
    return write;
  }

  Future<void> clear() {
    _checkpoint = null;
    return _replace(null);
  }

  Future<void> _replace(String? snapshot) {
    final write = (_pending[key] ?? Future<void>.value()).then((_) async {
      final prefs = await SharedPreferences.getInstance();
      if (snapshot == null && !prefs.containsKey(key)) return;
      final ok = snapshot == null
          ? await prefs.remove(key)
          : await prefs.setString(key, snapshot);
      if (!ok) throw StateError('Local canvas draft update failed');
    });
    final settled = write.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    _pending[key] = settled;
    settled.then((_) {
      if (identical(_pending[key], settled)) _pending.remove(key);
    });
    return write;
  }

  static StudyRecoveryBase compare(StudyDocument local, StudyDocument remote) {
    if (local.revision == remote.revision &&
        local.baseHash == remote.baseHash) {
      return StudyRecoveryBase.unchanged;
    }
    String contents(StudyDocument d) => jsonEncode(
      d.json(includeView: false)
        ..remove('revision')
        ..remove('base_hash'),
    );
    return contents(local) == contents(remote)
        ? StudyRecoveryBase.alreadySaved
        : StudyRecoveryBase.changed;
  }
}
